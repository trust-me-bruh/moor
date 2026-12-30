import AppKit
import Testing
@testable import Moor

/// Reads and picks from the menus of real apps, so these run on GitHub only, where Accessibility is allowed.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil
                                            && AXIsProcessTrusted(), "Opens other apps, so it only runs on GitHub"))
struct AppMenuBarTests {
    let settings = try! SettingsFolder()

    private func open(_ id: String) async throws -> pid_t {
        let url = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        try await Task.sleep(for: .seconds(10))
        return app.processIdentifier
    }

    /// Tries again while an app that has just opened is too busy to answer in time.
    private func commands(of process: pid_t, including titles: [String]) async throws -> [AppCommand] {
        for _ in 1...10 {
            let found = AppMenuBar.commands(of: process).new
            if Set(titles).isSubset(of: found.map(\.title)) { return found }
            try await Task.sleep(for: .seconds(1))
        }
        return []
    }

    @Test(arguments: [("com.apple.Safari", ["New Window", "New Private Window", "New Tab"]),
                      ("com.apple.TextEdit", ["New"])])
    func opensAWindowInARealApp(id: String, titles: [String]) async throws {
        let process = try await open(id)
        let choice = try #require(try await commands(of: process, including: titles).first { $0.title == titles[0] })
        let before = WindowRaiser.windows(of: process).count
        AppMenuBar.pick(choice, in: process)
        try await Task.sleep(for: .seconds(3))
        #expect(WindowRaiser.windows(of: process).count == before + 1)
    }

    /// The whole way from a tile's menu to the app, for a pinned app and for one that is only open.
    @Test func aTilesMenuStartsWithTheAppsCommands() async throws {
        let process = try await open("com.apple.TextEdit")
        _ = try await commands(of: process, including: ["New"])
        let path = try #require(NSRunningApplication(processIdentifier: process)?.bundleURL?.path)
        let item = DockItem(kind: .file, target: path)
        let store = settings.store([item])
        let pinned = NSMenu { ItemMenu.fill($0, for: item, in: store) }
        #expect(titles(pinned).hasPrefix("New, -, Show in Finder"))
        #expect(titles(NSMenu { ItemMenu.fill($0, forOpenApp: item, in: store) }).hasPrefix("New, -, Keep in Dock"))

        let before = WindowRaiser.windows(of: process).count
        try pick("New", in: pinned)
        try await Task.sleep(for: .seconds(3))
        #expect(WindowRaiser.windows(of: process).count == before + 1)
    }

    /// From a real quit to a real reopening.
    @Test func reopensAnAppThatWasQuit() async throws {
        let process = try await open("com.apple.TextEdit")
        let path = try #require(NSRunningApplication(processIdentifier: process)?.bundleURL?.path)
        let item = DockItem(kind: .file, target: path)
        let store = settings.store([item])
        #expect(store.reopenable == nil)

        store.quit(item, force: true)
        for _ in 1...10 where store.reopenable == nil { try await Task.sleep(for: .seconds(1)) }
        #expect(!store.isRunning(item))
        try pick("Reopen TextEdit", in: NSMenu { $0.addReopen(of: store) })
        for _ in 1...10 where !store.isRunning(item) { try await Task.sleep(for: .seconds(1)) }
        #expect(store.isRunning(item))
        #expect(store.reopenable == nil)
    }

    /// Running out of time halfway through a menu once crashed Moor.
    @Test func stopsReadingWhenTimeIsUp() async throws {
        let process = try await open("com.apple.TextEdit")
        #expect(AppMenuBar.commands(of: process, within: 0).new.isEmpty)
        for step in 1...20 { _ = AppMenuBar.commands(of: process, within: Double(step) / 200) }
    }

    @Test func anAppThatHangsDoesNotHoldUpTheMenu() async throws {
        let process = try await open("com.apple.TextEdit")
        kill(process, SIGSTOP)
        defer { kill(process, SIGCONT) }
        let start = Date()
        #expect(AppMenuBar.commands(of: process).new.isEmpty)
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test func switchesChromeProfiles() async throws {
        let url = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"))
        // Each launch makes a profile. The second one hands over to the first and quits.
        for profile in ["Default", "Profile 1"] {
            let options = NSWorkspace.OpenConfiguration()
            options.createsNewApplicationInstance = true
            options.arguments = ["--profile-directory=\(profile)", "--no-first-run", "--no-default-browser-check"]
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: options)
            try await Task.sleep(for: .seconds(8))
        }
        let chrome = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first)
        let process = chrome.processIdentifier
        let new = try await commands(of: process, including: ["New Tab", "New Window", "New Incognito Window"])
        #expect(new.map(\.title) == ["New Tab", "New Window", "New Incognito Window"])

        let profiles = AppMenuBar.commands(of: process).profiles
        #expect(profiles.count == 2)
        let other = try #require(profiles.first { !$0.isOn })
        AppMenuBar.pick(other, in: process)
        try await Task.sleep(for: .seconds(4))
        #expect(AppMenuBar.commands(of: process).profiles.filter(\.isOn).map(\.title) == [other.title])
    }
}
