import Foundation
import Testing
@testable import Moor

/// Updating from a disk image made by the test, in a temporary folder. Nothing is downloaded.
struct UpdaterTests {
    private let signer = #"identifier "test.moor""#

    @discardableResult
    private func run(_ tool: String, _ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func makeApp(_ version: String, at app: URL) throws {
        let programs = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: programs.appendingPathComponent("Moor"))
        let info = ["CFBundleIdentifier": "test.moor", "CFBundleExecutable": "Moor", "CFBundlePackageType": "APPL",
                    "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        #expect(try run("/usr/bin/codesign", "--force", "--sign", "-", app.path) == 0)
    }

    /// A disk image with the new version, and an installed Moor 0.1.0. Making one as make-installer.sh does is slow.
    private func prepare(_ version: String, in folder: SettingsFolder, asReleased: Bool = false,
                         change: (URL) throws -> Void = { _ in }) throws -> (image: URL, installed: URL) {
        let contents = folder.url.appendingPathComponent("contents")
        let new = contents.appendingPathComponent("Moor.app")
        try makeApp(version, at: new)
        try change(new)
        let image = folder.url.appendingPathComponent("download.dmg")
        let hdiutil = "/usr/bin/hdiutil"
        #expect(try asReleased
            ? run(hdiutil, "create", "-quiet", "-fs", "HFS+", "-format", "UDZO", "-srcfolder", contents.path, image.path) == 0
            : run(hdiutil, "makehybrid", "-quiet", "-hfs", "-o", image.path, contents.path) == 0)
        let installed = folder.url.appendingPathComponent("Moor.app")
        try makeApp("0.1.0", at: installed)
        return (image, installed)
    }

    /// Why an update was refused. The installed app has to be as it was.
    private func refusal(of image: URL, for installed: URL, requirement: String) async -> String {
        var reason = "It was installed"
        do {
            try await Updater.install(from: image, version: "0.2.0", at: installed, requirement: requirement)
        } catch {
            reason = error.localizedDescription
        }
        #expect(version(of: installed) == "0.1.0")
        return reason
    }

    private func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    @Test func installsTheNewVersion() async throws {
        let folder = try SettingsFolder()
        let (image, installed) = try prepare("0.2.0", in: folder, asReleased: true)
        // A download has no file extension that says what it is.
        let download = folder.url.appendingPathComponent("download.tmp")
        try FileManager.default.moveItem(at: image, to: download)
        try await Updater.install(from: download, version: "0.2.0", at: installed, requirement: signer)
        #expect(version(of: installed) == "0.2.0")
        #expect(try folder.names() == ["Moor.app", "contents", "download.tmp"])
    }

    @Test func refusesAnAppSignedBySomeoneElse() async throws {
        let folder = try SettingsFolder()
        let (image, installed) = try prepare("0.2.0", in: folder)
        // The real check, which this app does not pass.
        #expect(await refusal(of: image, for: installed, requirement: Updater.requirement).contains("trusted"))
    }

    @Test func refusesAnAppChangedAfterSigning() async throws {
        let folder = try SettingsFolder()
        let (image, installed) = try prepare("0.2.0", in: folder) { app in
            try Data("changed".utf8).write(to: app.appendingPathComponent("Contents/MacOS/Extra"))
        }
        #expect(await refusal(of: image, for: installed, requirement: signer).contains("trusted"))
    }

    /// An old release is signed too, but must not come in as the new one.
    @Test func refusesAnotherVersionThanPromised() async throws {
        let folder = try SettingsFolder()
        let (image, installed) = try prepare("0.0.9", in: folder)
        #expect(await refusal(of: image, for: installed, requirement: signer).contains("trusted"))
    }

    @Test func refusesABrokenDownload() async throws {
        let folder = try SettingsFolder()
        let (image, installed) = try prepare("0.2.0", in: folder)
        try Data("not a disk image".utf8).write(to: image)
        #expect(await refusal(of: image, for: installed, requirement: signer).contains("could not be opened"))
    }

    @Test func comparesVersionsAsNumbers() {
        #expect(Updater.isNewer("0.10.0", than: "0.9.1"))
        #expect(!Updater.isNewer("0.9.1", than: "0.10.0"))
        #expect(!Updater.isNewer("0.9.1", than: "0.9.1"))
    }

    @Test func readsTheVersionFromTheReleasePage() {
        func version(_ page: String) -> String? { Updater.version(fromRelease: URL(string: page)) }
        #expect(version("https://github.com/trust-me-bruh/moor/releases/tag/v0.7.0") == "0.7.0")
        // Where GitHub goes without a release, and a tag that is not a version.
        #expect(version("https://github.com/trust-me-bruh/moor/releases") == nil)
        #expect(version("https://github.com/trust-me-bruh/moor/releases/tag/nightly") == nil)
    }

    @Test func leavesHomebrewCopiesToHomebrew() {
        #expect(Updater.isFromHomebrew(URL(fileURLWithPath: "/opt/homebrew/Cellar/moor/0.7.0/Moor.app")))
        #expect(!Updater.isFromHomebrew(URL(fileURLWithPath: "/Applications/Moor.app")))
    }
}
