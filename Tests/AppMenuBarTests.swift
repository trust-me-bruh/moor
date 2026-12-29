import AppKit
import Testing
@testable import Moor

/// Reads and picks from the menus of real apps, so these run on GitHub only, where Accessibility is allowed.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil
                                            && AXIsProcessTrusted(), "Opens other apps, so it only runs on GitHub"))
struct AppMenuBarTests {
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
}
