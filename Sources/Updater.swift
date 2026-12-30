import AppKit
import Security

/// Update Moor, from the menus. Looks for a newer release on GitHub, and installs it in place of this copy.
/// Moor goes online only when this is picked.
enum Updater {
    static let title = "Update Moor…"
    static let releases = URL(string: "https://github.com/trust-me-bruh/moor/releases")!
    /// Only apps signed with the certificate that signs every released Moor are installed, wherever they come from.
    static let requirement = """
        identifier "io.github.jimmy1977.moor" and certificate leaf = H"1e638cd26379b4a3dc354d63aeb1b90453aa8fb4"
        """

    @MainActor private static var isBusy = false

    @MainActor static func run() {
        guard !isBusy else { return NSSound.beep() }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await update()
            } catch {
                let text = error.localizedDescription + "\n\nYou can also download Moor and install it yourself."
                if ask("Moor could not be updated", text, button: "Open Download Page") {
                    NSWorkspace.shared.open(releases.appendingPathComponent("latest"))
                }
            }
        }
    }

    @MainActor private static func update() async throws {
        let app = Bundle.main.bundleURL
        let current = version(of: app) ?? "0"
        let latest = try await latestVersion()
        guard isNewer(latest, than: current) else {
            return tell("Moor is up to date", "Moor \(current) is the latest version.")
        }
        if isFromHomebrew(app) {
            let command = "brew upgrade moor"
            if ask("Moor \(latest) is available", "You have Moor \(current), installed with Homebrew. Run “\(command)” "
                + "in Terminal, then choose Restart Moor from this menu.", button: "Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            return
        }
        guard ask("Update to Moor \(latest)?", "You have Moor \(current). Moor downloads the new version and restarts. "
            + "Your docks and settings stay.", button: "Update and Restart") else { return }
        let image = try await download(latest)
        defer { try? FileManager.default.removeItem(at: image) }
        try await install(from: image, version: latest, at: app)
        AppControl.quit(andOpen: app.path)
    }

    // MARK: Steps

    static func isNewer(_ version: String, than other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedDescending
    }

    /// Homebrew keeps track of what it installed, so it has to do the update itself.
    static func isFromHomebrew(_ app: URL) -> Bool {
        app.resolvingSymlinksInPath().path.contains("/Cellar/moor/")
    }

    /// Reads "0.7.0" from an address such as ".../releases/tag/v0.7.0".
    static func version(fromRelease page: URL?) -> String? {
        guard let page, page.pathComponents.dropLast().last == "tag",
              page.lastPathComponent.range(of: #"^v\d+\.\d+\.\d+$"#, options: .regularExpression) != nil else { return nil }
        return String(page.lastPathComponent.dropFirst())
    }

    /// GitHub sends the "latest" page on to that release's own page.
    private static func latestVersion() async throws -> String {
        var request = URLRequest(url: releases.appendingPathComponent("latest"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "HEAD"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let version = version(fromRelease: response.url) else {
            throw Installer.Failure(errorDescription: "GitHub did not say which version is the latest.")
        }
        return version
    }

    private static func download(_ version: String) async throws -> URL {
        let (file, response) = try await URLSession.shared.download(
            from: releases.appendingPathComponent("download/v\(version)/Moor.dmg"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw Installer.Failure(errorDescription: "Moor \(version) could not be downloaded.")
        }
        return file
    }

    /// Checks the copy that goes in, and leaves the installed app as it was if anything is wrong with it.
    static func install(from image: URL, version: String, at app: URL, requirement: String = requirement) async throws {
        let files = FileManager.default
        let mount = files.temporaryDirectory.appendingPathComponent("MoorUpdate-\(UUID().uuidString)")
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: mount) }
        try hdiutil("attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount.path, image.path)
        defer { try? hdiutil("detach", "-quiet", "-force", mount.path) }

        let copy = try Installer.prepare(mount.appendingPathComponent("Moor.app"), for: app)
        defer { try? files.removeItem(at: copy.deletingLastPathComponent()) }
        guard isSigned(copy, as: requirement), self.version(of: copy) == version else {
            throw Installer.Failure(errorDescription: "The download is not a Moor \(version) that can be trusted, "
                + "so it was not installed.")
        }
        try Installer.put(copy, at: app)
    }

    private static func isSigned(_ app: URL, as requirement: String) -> Bool {
        var code: SecStaticCode?
        var rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess
    }

    /// Read from the file, because Bundle remembers what an app at the same place said before.
    private static func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    private static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Installer.Failure(errorDescription: "The downloaded disk image could not be opened.")
        }
    }

    // MARK: Messages

    @MainActor private static func ask(_ title: String, _ text: String, button: String) -> Bool {
        show(title, text, buttons: [button, "Cancel"]) == .alertFirstButtonReturn
    }

    @MainActor private static func tell(_ title: String, _ text: String) { _ = show(title, text, buttons: ["OK"]) }

    @MainActor private static func show(_ title: String, _ text: String, buttons: [String]) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }
}
