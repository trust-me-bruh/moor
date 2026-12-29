import SwiftUI
import Testing
@testable import Moor

/// The unread counts on icons.
@MainActor
struct BadgeTests {
    let settings: SettingsFolder

    init() throws { settings = try SettingsFolder() }

    @Test func readsTheLabelThatMacOSKeeps() {
        #expect(Badge.label(in: ["label": "3"]) == "3")
        #expect(Badge.label(in: ["label": ""]) == nil)
        #expect(Badge.label(in: ["label": NSNull()]) == nil)
        #expect(Badge.label(in: NSNull()) == nil)
        #expect(Badge.label(in: nil) == nil)
    }

    @Test(arguments: [([], nil), (["3"], "3"), (["3", "12"], "15"), (["•"], "•"), (["•", "4"], "4"), (["•", "•"], "•"), (["99+"], "99+")]
          as [([String], String?)])
    func addsUpTheCountsInAFolder(labels: [String], expected: String?) {
        #expect(Badge.combined(labels) == expected)
    }

    @Test func showsEachAppsOwnCount() {
        let a = app("A"), b = app("B"), c = app("C"), group = folder("F", [a, b, a, c])
        let link = DockItem(kind: .link, target: "https://example.com")
        let store = settings.store([group, a, c, link])
        store.setBadges(["/Applications/A.app": "3", "/Applications/B.app": "2"])
        #expect(store.badge(of: a) == "3")
        #expect(store.badge(of: c) == nil)
        #expect(store.badge(of: link) == nil)
        #expect(store.badge(of: group) == "5", "An app that is in the folder twice counts once")
    }

    @Test func showsNothingWhenTurnedOff() {
        let a = app("A")
        let store = settings.store([a])
        store.setBadges(["/Applications/A.app": "3"])
        store.toggleBadges()
        #expect(store.badge(of: a) == nil)
        store.refreshBadges { _ in "1" }
        #expect(store.badges.isEmpty)
    }

    /// The call is not public, so this shows when a new macOS no longer has it.
    @Test func macOSStillHasTheCall() {
        #expect(BadgeReader.isAvailable)
    }

    @Test func aBadgeTakesNoRoom() {
        let store = settings.store([app("A"), app("B")])
        let previews = PreviewPopover(store: store)
        let host = NSHostingView(rootView: DockView(store: store, folders: FolderPopover(store: store, previews: previews),
                                                    previews: previews, magnifier: Magnifier()))
        let size = host.fittingSize
        store.setBadges(["/Applications/A.app": "1234567890"])
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize == size)
    }
}
