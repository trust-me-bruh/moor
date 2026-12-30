import AppKit

/// Puts Moor in Applications when it is opened from the downloaded disk image. A copy that is already open quits
/// first, and the new one opens at the end.
enum Installer {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static let destination = URL(fileURLWithPath: "/Applications/Moor.app")

    /// The disk image is read-only, and so is the hidden place macOS runs a downloaded app from until it is moved.
    static func isNeeded(for app: URL = Bundle.main.bundleURL) -> Bool {
        (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
    }

    /// Copies the app next to its destination first, so a failed copy leaves the installed one as it was.
    static func prepare(_ app: URL, for destination: URL) throws -> URL {
        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                   appropriateFor: destination, create: true)
        let copy = folder.appendingPathComponent(destination.lastPathComponent)
        do {
            try files.copyItem(at: app, to: copy)
            try removeDownloadMark(from: copy)
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
        return copy
    }

    static func put(_ copy: URL, at destination: URL) throws {
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: copy)
        } else {
            try FileManager.default.moveItem(at: copy, to: destination)
        }
    }

    /// This very app was just allowed under Open Anyway. Without this, macOS would ask again for its copy.
    private static func removeDownloadMark(from app: URL) throws {
        let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        for file in [app] + inside {
            if removexattr(file.path, "com.apple.quarantine", XATTR_NOFOLLOW) != 0, errno != ENOATTR {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    /// When a copy was opened, if macOS knows, and its process.
    typealias Copy = (opened: Date?, process: pid_t)

    static func isOlder(_ copy: Copy, than other: Copy) -> Bool {
        (copy.opened ?? .distantPast, copy.process) < (other.opened ?? .distantPast, other.process)
    }

    /// Asks the other open copies to quit and waits for them, so two docks never show at once. Copies that start
    /// together would close each other, so a dock asks only older ones.
    @MainActor static func quitOthers(olderOnly: Bool = false) async throws {
        func copy(_ app: NSRunningApplication) -> Copy { (app.launchDate, app.processIdentifier) }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != .current && (!olderOnly || isOlder(copy($0), than: copy(.current))) }
        others.forEach { $0.terminate() }
        for _ in 0..<50 where others.contains(where: { !$0.isTerminated }) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if others.contains(where: { !$0.isTerminated }) {
            throw Failure(errorDescription: "The Moor that is open did not quit.")
        }
    }
}

/// Runs instead of the dock when Moor is opened from the disk image.
@MainActor
final class InstallerDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            if confirm() { await install() } else { NSApp.terminate(nil) }
        }
    }

    private func confirm() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Install Moor \(Self.version(of: Bundle.main) ?? "")?"
        if let installed = Bundle(url: Installer.destination) {
            alert.informativeText = "This replaces Moor \(Self.version(of: installed) ?? "") in Applications. "
                + "If Moor is open, it quits and opens again. Your docks and settings stay."
        } else {
            alert.informativeText = "Moor goes in your Applications folder and then opens."
        }
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func install() async {
        do {
            let copy = try Installer.prepare(Bundle.main.bundleURL, for: Installer.destination)
            defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
            try await Installer.quitOthers()
            try Installer.put(copy, at: Installer.destination)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Moor could not be installed"
            alert.informativeText = error.localizedDescription
                + "\n\nQuit Moor from its menu if it is open. Then drag Moor from the disk image onto Applications."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            // Puts back the dock that was open, if there is one.
            guard FileManager.default.fileExists(atPath: Installer.destination.path) else { return NSApp.terminate(nil) }
        }
        AppControl.quit(andOpen: Installer.destination.path)
    }

    private static func version(of app: Bundle) -> String? {
        app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
}
