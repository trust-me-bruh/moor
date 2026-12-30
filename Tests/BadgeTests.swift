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

    @Test func turningThemBackOnReadsThemAgain() {
        let store = settings.store([])
        store.toggleBadges()
        #expect(!store.config.showsBadges)
        store.toggleBadges()
        #expect(store.config.showsBadges)
        store.refreshBadges { _ in "1" }
        #expect(Set(store.badges.keys) == Set(store.runningApps))
    }

    @Test func looksUpEveryOpenApp() {
        let store = settings.store([])
        store.refreshBadges { _ in "4" }
        #expect(Set(store.badges.keys) == Set(store.runningApps))
        #expect(store.badges.values.allSatisfy { $0 == "4" })
        store.refreshBadges { _ in nil }
        #expect(store.badges.isEmpty, "A count goes away once everything is read")
    }

    @Test func findsAnAppThroughALink() throws {
        let real = settings.url.appendingPathComponent("Real.app"), link = settings.url.appendingPathComponent("Link.app")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let item = DockItem(kind: .file, target: link.path)
        let store = settings.store([item])
        store.setBadges([real.resolvingSymlinksInPath().path: "8"])
        #expect(store.badge(of: item) == "8")
    }

    @Test func keepsLookingForNewCounts() async throws {
        let store = settings.store([])
        try #require(!store.runningApps.isEmpty, "Needs an open app, such as Finder")
        var count = "1"
        let watcher = BadgeWatcher(store: store, every: 0.05) { _ in count }
        #expect(Set(store.badges.values) == ["1"])
        count = "2"
        for _ in 0..<100 where Set(store.badges.values) != ["2"] { try await Task.sleep(for: .seconds(0.05)) }
        #expect(Set(store.badges.values) == ["2"])
        withExtendedLifetime(watcher) {}
    }

    /// The call is not public, so this shows when a new macOS no longer has it.
    @Test func macOSStillHasTheCall() {
        #expect(BadgeReader.isAvailable)
    }

    // MARK: Drawing

    private func host(_ store: DockStore) -> NSHostingView<DockView> {
        let previews = PreviewPopover(store: store)
        return NSHostingView(rootView: DockView(store: store, folders: FolderPopover(store: store, previews: previews),
                                                previews: previews, magnifier: Magnifier()))
    }

    /// Draws the dock into a picture, with no window, and counts the pixels in the badge's red.
    private func redPixels(_ store: DockStore) throws -> Int {
        let host = host(store)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        var count = 0
        for x in 0..<picture.pixelsWide {
            for y in 0..<picture.pixelsHigh {
                guard let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.alphaComponent > 0.9 && color.redComponent > 0.75 && color.greenComponent < 0.4
                    && color.blueComponent < 0.4 { count += 1 }
            }
        }
        return count
    }

    @Test(arguments: [false, true]) func drawsTheBadgeOnAnAppAndOnAFolder(inFolder: Bool) throws {
        let store = settings.store(inFolder ? [folder("F", [app("A")])] : [app("A")])
        #expect(try redPixels(store) == 0)
        store.setBadges(["/Applications/A.app": "3"])
        #expect(try redPixels(store) > 50)
        store.toggleBadges()
        #expect(try redPixels(store) == 0)
    }

    @Test(arguments: ["3", "128", "1234567890"], [36, 48, 64, 102] as [CGFloat])
    func aBadgeIsNoWiderThanItsIcon(label: String, size: CGFloat) {
        let width = NSHostingView(rootView: BadgeMark(label: label, size: size)).fittingSize.width
        #expect(width > 0 && width <= size)
    }

    @Test func aBadgeTakesNoRoom() {
        let store = settings.store([app("A"), app("B")])
        let host = host(store)
        let size = host.fittingSize
        store.setBadges(["/Applications/A.app": "1234567890"])
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize == size)
    }
}
