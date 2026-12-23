import Foundation
import Testing
@testable import Moor

/// Installing from the disk image, in a temporary folder instead of Applications.
struct InstallerTests {
    private func makeApp(_ name: String, saying text: String, in folder: SettingsFolder) throws -> URL {
        let app = folder.url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: app.appendingPathComponent("Contents/Moor"))
        return app
    }

    private func text(in app: URL) throws -> String {
        try String(contentsOf: app.appendingPathComponent("Contents/Moor"), encoding: .utf8)
    }

    @Test func replacesTheInstalledApp() throws {
        let folder = try SettingsFolder()
        let new = try makeApp("New.app", saying: "new", in: folder)
        let installed = try makeApp("Moor.app", saying: "old", in: folder)
        let copy = try Installer.prepare(new, for: installed)
        #expect(try text(in: installed) == "old")
        try Installer.put(copy, at: installed)
        #expect(try text(in: installed) == "new")
        #expect(try folder.names() == ["Moor.app", "New.app"])
    }

    @Test func installsWhereThereWasNone() throws {
        let folder = try SettingsFolder()
        let new = try makeApp("New.app", saying: "new", in: folder)
        let destination = folder.url.appendingPathComponent("Moor.app")
        try Installer.put(try Installer.prepare(new, for: destination), at: destination)
        #expect(try text(in: destination) == "new")
    }

    @Test func removesTheDownloadMark() throws {
        let folder = try SettingsFolder()
        let new = try makeApp("New.app", saying: "new", in: folder)
        let mark = "com.apple.quarantine"
        let value = Array("0081;00000000;Test;".utf8)
        for file in [new, new.appendingPathComponent("Contents/Moor")] {
            #expect(setxattr(file.path, mark, value, value.count, 0, 0) == 0)
        }
        let copy = try Installer.prepare(new, for: folder.url.appendingPathComponent("Moor.app"))
        for file in [copy, copy.appendingPathComponent("Contents/Moor")] {
            #expect(getxattr(file.path, mark, nil, 0, 0, 0) == -1)
        }
    }

    @Test func runsAsTheDockFromAnOrdinaryFolder() throws {
        let folder = try SettingsFolder()
        #expect(!Installer.isNeeded(for: try makeApp("Moor.app", saying: "", in: folder)))
    }
}
