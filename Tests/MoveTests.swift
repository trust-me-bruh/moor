import SwiftUI
import Testing
@testable import Moor

/// Where a tile lands when it is moved along the dock.
struct TileSlotTests {
    /// Three icons beside a fourth one, whose places have their middles at 24, 80, 136 and 192.
    @Test(arguments: [(24, 0), (51, 0), (53, 1), (80, 1), (107, 1), (109, 2), (192, 3), (-500, 0), (900, 3)] as [(CGFloat, Int)])
    func picksTheNearestPlace(center: CGFloat, index: Int) {
        #expect(TileSlots.nearest(to: center, length: 48, others: [48, 48, 48], spacing: 8) == index)
    }

    /// Past the middle of a 100 point clock and its gap, which is the same place in both directions.
    @Test(arguments: [(77, 0), (79, 1)] as [(CGFloat, Int)])
    func allowsForLongerTiles(center: CGFloat, index: Int) {
        #expect(TileSlots.nearest(to: center, length: 48, others: [100], spacing: 8) == index)
    }

    @Test func staysPutAlone() {
        #expect(TileSlots.nearest(to: 300, length: 48, others: [], spacing: 8) == 0)
    }
}

/// Clicks, holds and drags on the real dock. SwiftUI only takes clicks in a window that is on the screen, so these run
/// on GitHub and are skipped on your own Mac. Nothing is opened.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil,
                                        "Shows a dock on the screen, so it only runs on GitHub"))
final class HoldAndMoveTests {
    let settings: SettingsFolder
    private let magnifier = Magnifier()
    private var folders: FolderPopover?
    private var window: NSWindow?
    private var opened: [String] = []
    private var dockDrags = 0
    private var moves: [Bool] = []

    init() throws { settings = try SettingsFolder() }

    deinit { MainActor.assumeIsolated { window?.close() } }

    private func dock(_ items: [DockItem], isVertical: Bool = false) async throws -> DockStore {
        _ = NSApplication.shared
        let store = settings.store(items)
        store.update { $0.vertical = isVertical }
        let previews = PreviewPopover(store: store)
        let folders = FolderPopover(store: store, previews: previews)
        self.folders = folders
        var view = DockView(store: store, folders: folders,
                            previews: previews, magnifier: magnifier)
        view.onOpen = { [weak self] in self?.opened.append(layout([$0])) }
        view.onDrag = { [weak self] _ in self?.dockDrags += 1 }
        view.onTileMove = { [weak self] in self?.moves.append($0) }
        let host = DockHostingView(rootView: view)
        let window = NSPanel(contentRect: NSRect(origin: NSPoint(x: 200, y: 200), size: host.fittingSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        try await pause(0.3)
        return store
    }

    private func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    /// The place is measured along the dock from its start.
    private func send(_ type: NSEvent.EventType, at place: CGFloat) throws {
        let window = try #require(window)
        let size = window.frame.size
        let isVertical = size.height > size.width
        let point = isVertical ? NSPoint(x: size.width / 2, y: size.height - place) : NSPoint(x: place, y: size.height / 2)
        window.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1)))
    }

    private func press(at start: CGFloat, hold: Double, dragTo end: CGFloat? = nil) async throws {
        try send(.leftMouseDown, at: start)
        if hold == long { try await waitForLift() } else { try await pause(hold) }
        if let end {
            for step in 1...10 {
                try send(.leftMouseDragged, at: start + (end - start) * CGFloat(step) / 10)
                try await pause(0.02)
            }
        }
        try send(.leftMouseUp, at: end ?? start)
        try await pause(0.3)
    }

    private let long = DockView.holdTime + 0.25

    /// Holds until the tile is picked up, because a busy Mac can notice that later than `long`.
    private func waitForLift() async throws {
        let before = moves.count
        try await pause(long)
        for _ in 0..<60 where moves.count == before { try await pause(0.05) }
    }

    /// The middle of an icon on a dock that has only icons before it.
    private func icon(_ index: Int) -> CGFloat { DockView.padding + 24 + CGFloat(index) * 56 }

    @Test(arguments: [false, true]) func holdingAndDraggingMovesTheIcon(isVertical: Bool) async throws {
        let store = try await dock([app("A"), app("B"), app("C"), app("D")], isVertical: isVertical)
        try await press(at: icon(0), hold: long, dragTo: icon(2))
        #expect(layout(store) == "B C A D")
        try await press(at: icon(3), hold: long, dragTo: icon(0) - 30)
        #expect(layout(store) == "D B C A")
        #expect(dockDrags == 0, "The dock stays where it is")
        #expect(opened == [])
        #expect(moves == [true, false, true, false])
    }

    @Test func draggingWithoutHoldingMovesTheDock() async throws {
        let store = try await dock([app("A"), app("B"), app("C")])
        try await press(at: icon(0), hold: 0.05, dragTo: icon(2))
        #expect(layout(store) == "A B C")
        #expect(dockDrags > 0)
        #expect(opened == [] && moves == [])
    }

    @Test func aClickStillOpensTheApp() async throws {
        let store = try await dock([app("A"), app("B")])
        try await press(at: icon(1), hold: 0.08)
        #expect(opened == ["B"])
        #expect(layout(store) == "A B")
        #expect(moves == [] && dockDrags == 0)
    }

    @Test func lettingGoWithoutDraggingChangesNothing() async throws {
        let store = try await dock([app("A"), app("B")])
        try await press(at: icon(0), hold: long)
        #expect(layout(store) == "A B")
        #expect(opened == [] && dockDrags == 0)
        #expect(moves == [true, false])
        // And the next click works as usual.
        try await press(at: icon(0), hold: 0.08)
        #expect(opened == ["A"])
    }

    /// Magnified icons shrink back after the hold, which moves everything under the pointer.
    @Test func movesAMagnifiedIcon() async throws {
        let store = try await dock([app("A"), app("B"), app("C"), app("D")])
        magnifier.shape = MagnifiedShape(scales: [:], offset: 30, thickness: 55, isNearStart: false)
        try await pause(0.1)
        try send(.leftMouseDown, at: icon(1) + 30)
        try await waitForLift()
        try send(.leftMouseDragged, at: icon(1) + 40)
        #expect(moves == [true])
        magnifier.shape = nil
        try await pause(0.1)
        for place in [icon(1) + 60, icon(2), icon(2) + 10] {
            try send(.leftMouseDragged, at: place)
            try await pause(0.03)
        }
        try send(.leftMouseUp, at: icon(2) + 10)
        try await pause(0.3)
        #expect(layout(store) == "A C B D")
        #expect(dockDrags == 0 && opened == [])
    }

    @Test func movesFolders() async throws {
        let store = try await dock([folder("F", [app("X")]), app("A"), app("B")])
        try await press(at: icon(0), hold: long, dragTo: icon(1))
        #expect(layout(store) == "A [F: X] B")
        #expect(dockDrags == 0)
    }

    @Test func onlyAClickOpensAFolder() async throws {
        _ = try await dock([folder("F", [app("X")]), app("A")])
        let folders = try #require(folders)
        try await press(at: icon(0), hold: long)
        #expect(!folders.isOpen)
        try await press(at: icon(0), hold: 0.08)
        #expect(folders.isOpen)
        folders.close()
    }

    @Test func dividersStillNeedNoHold() async throws {
        let store = try await dock([app("A"), DockItem(kind: .divider), app("B"), app("C")])
        let divider = DockView.padding + 48 + 8 + 7
        try await press(at: divider, hold: 0.05, dragTo: divider + 60)
        #expect(layout(store) == "A B | C")
        #expect(dockDrags == 0)
        #expect(moves == [true, false])
    }
}
