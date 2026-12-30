import AppKit
import Testing
@testable import Moor

/// Hides and shows the real dock, so this runs on GitHub and is skipped on your own Mac.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil,
                                        "Shows a dock on the screen, so it only runs on GitHub"))
struct PanelTests {
    /// The menu for this is in the menu bar, so the dock is usually hidden at that moment.
    @Test func takesClicksAgainWhenHidingIsTurnedOffWhileHidden() async throws {
        _ = NSApplication.shared
        let settings = try SettingsFolder()
        let store = settings.store([app("A"), app("B")])
        // Away from the pointer, so that the dock hides.
        let screen = try #require(NSScreen.screens.first).frame
        store.update {
            $0.edge = NSEvent.mouseLocation.x > screen.midX ? .left : .right
            $0.autoHide = true
        }
        let dock = DockPanelController(store: store)
        defer { withExtendedLifetime(dock) {} }
        let panel = try #require(NSApp.windows.first { $0.level == .statusBar && $0.contentView is DockHostingView })
        defer { panel.close() }

        try await wait("the dock hides") { panel.alphaValue == 0 }
        #expect(panel.ignoresMouseEvents, "A hidden dock leaves clicks to what is behind it")
        store.update { $0.autoHide = false }
        try await wait("the dock shows") { panel.alphaValue == 1 }
        #expect(!panel.ignoresMouseEvents)
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async throws {
        for _ in 0..<200 where !isTrue() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(isTrue(), what)
    }
}
