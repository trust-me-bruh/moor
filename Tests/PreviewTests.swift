import AppKit
import Testing
@testable import Moor

/// Which of an app's windows a preview stands for.
struct WindowMatchTests {
    private static let place = CGRect(x: 100, y: 80, width: 800, height: 560)
    private let second = AppWindow(id: 2, title: "Two", frame: place, isOnScreen: true)

    /// Chrome adds its own name to the titles it gives Accessibility, and these windows are in the same place.
    @Test func goesByIdWhenTitlesAndPlacesDoNotHelp() {
        #expect(WindowRaiser.match(second, ids: [1, 2], titles: ["One - Google Chrome", "Two - Google Chrome"],
                                   frames: [Self.place, Self.place]) == 1)
    }

    @Test func leavesOutAWindowTheAppDoesNotList() {
        #expect(WindowRaiser.match(second, ids: [1, 3], titles: ["One", "Two"], frames: [Self.place, Self.place]) == nil)
    }

    @Test func goesByTitleAndPlaceWithoutIds() {
        #expect(WindowRaiser.match(second, ids: [nil, nil], titles: ["One", "Two"], frames: [Self.place, Self.place]) == 1)
        #expect(WindowRaiser.match(second, ids: [nil, nil], titles: ["A", "B"], frames: [nil, Self.place]) == 1)
        #expect(WindowRaiser.match(second, ids: [nil, nil], titles: ["A", "B"], frames: [Self.place, Self.place]) == nil)
    }
}

/// Opens real previews, so these run on GitHub and are skipped on your own Mac.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil,
                                        "Shows a preview on the screen, so it only runs on GitHub"))
final class PreviewPopoverTests {
    private let settings: SettingsFolder
    private var window: NSWindow?

    init() throws { settings = try SettingsFolder() }

    deinit { MainActor.assumeIsolated { window?.close() } }

    /// The first preview closes a moment after the pointer leaves its tile. That must not stop the next one, which is
    /// still waiting to open then.
    @Test func openingTheNextPreviewSurvivesTheLastOneClosing() async throws {
        _ = NSApplication.shared
        // Always running, on every Mac.
        let finder = DockItem(kind: .file, target: "/System/Library/CoreServices/Finder.app")
        let store = settings.store([finder])
        store.update { $0.windowPreviews = true }
        try #require(store.isRunning(finder))
        // Where Screen Recording is allowed, only an app with an open window has a preview.
        NSWorkspace.shared.open(settings.url)
        try await waitForPictures(of: finder, in: store)
        let (first, second) = try tiles()
        let previews = PreviewPopover(store: store)

        // The first one closes about 400 milliseconds after it opened, and the next one takes 250 to get ready.
        for delay in [100, 150, 200, 250, 300] {
            try await openFirst(previews, finder, at: first)
            try await Task.sleep(for: .milliseconds(delay))
            previews.pointerLeft(first)
            previews.pointerEntered(finder, at: second)
            // Long enough for the first one to close.
            try await Task.sleep(for: .milliseconds(200))
            try await wait("the next preview opens \(delay) milliseconds after the first") { previews.anchor === second }
            previews.close()
        }
    }

    /// The real Music app is open, but a made-up player answers for it, so this needs no permission and plays nothing.
    @Test func theSongShowsWithWindowPreviewsOff() async throws {
        _ = NSApplication.shared
        let music = DockItem(kind: .file, target: "/System/Applications/Music.app")
        let store = settings.store([music])
        try #require(!store.config.showsPreviews)
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        let opened = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: music.target ?? ""),
                                                                  configuration: options)
        defer { opened.terminate() }
        try await wait("Moor sees that Music is open") { store.isRunning(music) }
        let player = FakePlayer(.song(NowPlayingModelTests.song))
        let previews = PreviewPopover(store: store) { _, _ in player.connection }
        let (tile, _) = try tiles()

        try await openFirst(previews, music, at: tile)
        previews.close()

        player.reading = .nothing
        previews.pointerEntered(music, at: tile)
        try await Task.sleep(for: .seconds(1))
        #expect(!previews.isOpen)

        player.reading = .song(NowPlayingModelTests.song)
        store.update { $0.nowPlaying = false }
        // The dock closes previews after a change to its settings.
        try await Task.sleep(for: .milliseconds(200))
        previews.pointerEntered(music, at: tile)
        try await Task.sleep(for: .seconds(1))
        #expect(!previews.isOpen)
    }

    /// Two tiles in a window away from the real pointer, so that it counts as having left them.
    private func tiles() throws -> (NSView, NSView) {
        let screen = try #require(NSScreen.main).visibleFrame
        let isLeft = NSEvent.mouseLocation.x > screen.midX
        let window = NSPanel(contentRect: NSRect(x: isLeft ? screen.minX + 200 : screen.maxX - 350, y: screen.minY + 20,
                                                 width: 120, height: 50),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let tiles = [NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 50)),
                     NSView(frame: NSRect(x: 70, y: 0, width: 50, height: 50))]
        tiles.forEach { window.contentView?.addSubview($0) }
        window.orderFrontRegardless()
        self.window = window
        return (tiles[0], tiles[1])
    }

    /// A Mac that has just started can take seconds to show the window and to take its first picture. A preview that is
    /// asked for before the window is there never opens.
    private func waitForPictures(of item: DockItem, in store: DockStore) async throws {
        guard PreviewAccess.canSeeWindows, #available(macOS 14, *) else { return }
        let model = PreviewModel(item: item)
        let end = ContinuousClock.now + .seconds(60)
        while model.pictures.isEmpty && ContinuousClock.now < end {
            await model.refresh(processes: store.processes(of: item), scale: 1)
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(!model.pictures.isEmpty, "Finder shows a window that macOS can take a picture of")
    }

    /// Only sets the scene, so it may try again. Any app that opens or quits in the meantime stops a preview.
    private func openFirst(_ previews: PreviewPopover, _ item: DockItem, at tile: NSView) async throws {
        for _ in 1...3 where !previews.isOpen {
            previews.pointerEntered(item, at: tile)
            let end = ContinuousClock.now + .seconds(5)
            while !previews.isOpen && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        }
        try #require(previews.isOpen, "the first preview opens")
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async throws {
        // A preview that is stopped never opens, so a long wait hides nothing. A busy Mac can need several seconds.
        let end = ContinuousClock.now + .seconds(15)
        while !isTrue() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        try #require(isTrue(), what)
    }
}
