import AppKit
import SwiftUI
import Testing
@testable import Moor

/// Files that wait on the dock's shelf.
@MainActor
struct ShelfTests {
    let settings: SettingsFolder
    let store: DockStore

    init() throws {
        settings = try SettingsFolder()
        store = settings.store([app("A")])
    }

    /// A real file, which goes away with the test's settings.
    private func file(_ name: String, _ text: String = "text") throws -> URL {
        let url = settings.url.resolvingSymlinksInPath().appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private var names: [String] { store.shelf.map { URL(fileURLWithPath: $0.path).lastPathComponent } }

    private func dragger(isOnShelf: Bool = false) -> ShelfDragger { ShelfDragger(store: store) { _ in isOnShelf } }

    // MARK: Putting files on it

    @Test func holdsEachFileOnce() throws {
        let one = try file("one.txt"), two = try file("two.txt")
        #expect(store.shelve([one, two]))
        #expect(store.shelve([one]))
        #expect(names == ["one.txt", "two.txt"])
        #expect(layout(store) == "A", "Files on the shelf are not pinned")
    }

    @Test func leavesOutWebLinks() throws {
        let link = try #require(URL(string: "https://example.com"))
        #expect(!store.shelve([link]))
        #expect(store.config.shelf == nil)
        #expect(store.shelve([link, try file("one.txt")]))
        #expect(names == ["one.txt"])
    }

    @Test func staysWhenTheSetupChangesAndAfterARestart() throws {
        store.shelve([try file("one.txt")])
        store.addSetup(named: "Other")
        #expect(names == ["one.txt"])
        #expect(settings.store().shelf == store.shelf)
    }

    @Test func readsSettingsWithoutAShelf() throws {
        let old = try SettingsFolder(SettingsTests.first).store()
        #expect(old.shelf.isEmpty)
        #expect(old.config.showsShelf)
    }

    // MARK: Files that change

    @Test func followsAFileThatWasMoved() throws {
        let old = try file("old.txt")
        let new = old.deletingLastPathComponent().appendingPathComponent("new.txt")
        store.shelve([old])
        try FileManager.default.moveItem(at: old, to: new)
        store.followShelf()
        #expect(names == ["new.txt"])
        #expect(store.shelf[0].exists)
    }

    /// Many apps save this way. The old file still exists under another name.
    @Test func staysWithAFileThatWasReplaced() throws {
        let url = try file("one.txt")
        store.shelve([url])
        try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent("one~.txt"))
        _ = try file("one.txt", "newer")
        store.followShelf()
        #expect(names == ["one.txt"])
    }

    @Test func keepsAFileItCannotFind() throws {
        let url = try file("one.txt")
        store.shelve([url])
        try FileManager.default.removeItem(at: url)
        store.followShelf()
        #expect(names == ["one.txt"])
        #expect(!store.shelf[0].exists)
    }

    // MARK: Taking files off

    @Test func onlyFilesThatWereTakenLeave() throws {
        let one = try file("one.txt"), two = try file("two.txt")
        store.shelve([one, two])
        let dragger = dragger()
        dragger.start([store.shelf[0]])
        dragger.end(at: .zero, operation: [])
        #expect(names == ["one.txt", "two.txt"], "Nothing took it")
        dragger.start([store.shelf[0]])
        dragger.end(at: .zero, operation: .copy)
        #expect(names == ["two.txt"])
        dragger.end(at: .zero, operation: .copy)
        #expect(names == ["two.txt"], "That drag was over")
    }

    @Test func aFilePutBackStays() throws {
        store.shelve([try file("one.txt")])
        let dragger = dragger(isOnShelf: true)
        dragger.start(store.shelf)
        dragger.end(at: .zero, operation: .copy)
        #expect(names == ["one.txt"])
    }

    @Test func neverLetsAnyoneMoveOrDeleteTheOriginals() {
        #expect(ShelfDragger.allowed.contains(.copy))
        #expect(ShelfDragger.allowed.isDisjoint(with: [.move, .delete, .generic]))
    }

    @Test func removingAndClearingLeaveTheFilesAlone() throws {
        let urls = try ["one.txt", "two.txt", "three.txt"].map { try file($0) }
        store.shelve(urls)
        try pick("Remove from Shelf", in: NSMenu { ShelfMenu.fill($0, for: store.shelf[1], in: store) })
        #expect(names == ["one.txt", "three.txt"])
        try pick("Clear Shelf", in: NSMenu { ShelfMenu.fill($0, in: store) })
        #expect(names == [])
        #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(NSMenu { ShelfMenu.fill($0, in: store) }.item(withTitle: "Clear Shelf")?.isEnabled == false)
    }

    // MARK: On the dock

    @Test(arguments: [false, true]) func hidingItMakesRoomAndKeepsTheFiles(isVertical: Bool) throws {
        store.shelve([try file("one.txt")])
        store.update { $0.vertical = isVertical }
        let previews = PreviewPopover(store: store)
        func length() -> CGFloat {
            let host = NSHostingView(rootView: DockView(
                store: store, folders: FolderPopover(store: store, previews: previews), previews: previews,
                magnifier: Magnifier()))
            return isVertical ? host.fittingSize.height : host.fittingSize.width
        }
        let shown = length()
        try pick("Hide File Shelf", in: NSMenu { ShelfMenu.fill($0, in: store) })
        #expect(!store.config.showsShelf)
        // An icon is as long as its dot and the gap before it are, on a vertical dock.
        #expect(isClose(shown - length(), 48 + DockView.spacing + (isVertical ? 7 : 0), within: 0.5))
        store.toggleShelf()
        #expect(names == ["one.txt"])
    }
}

/// Drags files onto the real dock and off its shelf with the real pointer, so these run on GitHub only.
/// They need the app itself to run, so test.sh gives them a process of their own.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil,
                                        "Moves the pointer, so it only runs on GitHub"))
final class ShelfDragTests {
    let settings: SettingsFolder
    let store: DockStore
    private let folders: FolderPopover
    private let magnifier = Magnifier()
    private let dock: NSWindow
    /// A window beside the dock that files are dragged from or to.
    private let other: NSWindow
    private let target = DropTarget(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
    private var dockDrags = 0
    private let source = PlainSource()

    init() throws {
        _ = NSApplication.shared
        _ = MenuClickTests.startApp
        settings = try SettingsFolder()
        store = settings.store([app("A"), app("B")])
        let previews = PreviewPopover(store: store)
        folders = FolderPopover(store: store, previews: previews)
        func panel(_ view: NSView, at origin: NSPoint, size: NSSize) -> NSWindow {
            let window = NSPanel(contentRect: NSRect(origin: origin, size: size),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .statusBar
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.orderFrontRegardless()
            return window
        }
        let host = DockHostingView(rootView: DockView(store: store, folders: folders, previews: previews,
                                                      magnifier: magnifier))
        dock = panel(host, at: NSPoint(x: 200, y: 200), size: host.fittingSize)
        other = panel(target, at: NSPoint(x: 600, y: 200), size: target.frame.size)
        host.rootView.onDrag = { [weak self] _ in self?.dockDrags += 1 }
    }

    deinit {
        MainActor.assumeIsolated {
            folders.close()
            dock.close()
            other.close()
        }
    }

    private func file(_ name: String) throws -> URL {
        let url = settings.url.resolvingSymlinksInPath().appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url
    }

    /// On the dock, whose shelf follows two icons.
    private func tile(_ index: Int) -> NSPoint {
        NSPoint(x: dock.frame.minX + DockView.padding + 24 + CGFloat(index) * 56, y: dock.frame.midY)
    }

    private var outside: NSPoint { NSPoint(x: other.frame.midX, y: other.frame.midY) }

    /// Presses at the first point, goes to the others and lets go. macOS measures these from the top left.
    private func mouse(_ points: NSPoint...) async throws {
        let height = try #require(NSScreen.screens.first).frame.height
        func post(_ type: CGEventType, _ point: NSPoint) async throws {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: point.x, y: height - point.y),
                    mouseButton: .left)?.post(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(30))
        }
        try await post(.mouseMoved, points[0])
        try await post(.leftMouseDown, points[0])
        try await Task.sleep(for: .milliseconds(100))
        for (from, to) in zip(points, points.dropFirst()) {
            for step in 1...15 {
                let part = CGFloat(step) / 15
                try await post(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        try await post(.leftMouseUp, points[points.count - 1])
        try await Task.sleep(for: .milliseconds(300))
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async throws {
        for _ in 0..<100 where !isTrue() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(isTrue(), what)
    }

    private func drop(_ url: URL, at point: NSPoint) async throws {
        let view = ShelfDragView(frame: target.frame)
        view.onDrag = { [source] view, event in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(NSRect(x: 40, y: 40, width: 32, height: 32), contents: NSImage(size: NSSize(width: 32, height: 32)))
            view.beginDraggingSession(with: [item], event: event, source: source)
        }
        other.contentView = view
        try await mouse(outside, point)
        other.contentView = target
    }

    /// Clicks the shelf on the dock and returns the window that opens.
    private func openShelf() async throws -> NSWindow {
        try await mouse(tile(2))
        try await wait("the shelf opens") { shelfWindow != nil }
        // It fades in.
        try await Task.sleep(for: .milliseconds(500))
        return try #require(shelfWindow)
    }

    private var shelfWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && !areas(in: $0.contentView).isEmpty }
    }

    private func areas(in view: NSView?) -> [ShelfDragView] {
        guard let view, view !== other.contentView else { return [] }
        return (view as? ShelfDragView).map { [$0] } ?? view.subviews.flatMap(areas)
    }

    private func middle(of view: NSView) throws -> NSPoint {
        let frame = try #require(view.window).convertToScreen(view.convert(view.bounds, to: nil))
        return NSPoint(x: frame.midX, y: frame.midY)
    }

    private var names: [String] { store.shelf.map { URL(fileURLWithPath: $0.path).lastPathComponent } }

    @Test func aDropOnTheShelfWaitsThere() async throws {
        try await drop(try file("one.txt"), at: tile(2))
        try await wait("the file is on the shelf") { names == ["one.txt"] }
        #expect(layout(store) == "A B")
        #expect(dockDrags == 0)
    }

    /// As before there was a shelf.
    @Test func aDropOnAnIconStillPinsTheFile() async throws {
        try await drop(try file("one.txt"), at: tile(0))
        try await wait("the file is pinned") { layout(store) == "A B one" }
        #expect(names == [])
    }

    @Test func aFileDraggedOffIsHandedOverAndLeaves() async throws {
        let one = try file("one.txt"), two = try file("two.txt")
        store.shelve([one, two])
        let window = try await openShelf()
        // The first one drags them all.
        let views = areas(in: window.contentView)
        try #require(views.count == 3)
        try await mouse(middle(of: views[1]), outside)
        try await wait("the file arrives") { target.dropped == [[one.path]] }
        try await wait("it leaves the shelf") { names == ["two.txt"] }
        #expect(target.offered == [.copy, .link])
        #expect(folders.isOpen, "There is another file to drag")
        #expect(dockDrags == 0, "The dock stays where it is")
        #expect(FileManager.default.fileExists(atPath: one.path))
    }

    @Test func allFilesCanGoTogether() async throws {
        let urls = try ["one.txt", "two.txt", "three.txt"].map { try file($0) }
        store.shelve(urls)
        let window = try await openShelf()
        try await mouse(middle(of: try #require(areas(in: window.contentView).first)), outside)
        try await wait("the files arrive") { target.dropped == [urls.map(\.path)] }
        try await wait("the shelf is empty") { names == [] }
        try await wait("the empty shelf closes") { !folders.isOpen }
    }

    @Test func aFileDroppedWhereNothingTakesItStays() async throws {
        store.shelve([try file("one.txt")])
        target.accepts = false
        let window = try await openShelf()
        try await mouse(middle(of: try #require(areas(in: window.contentView).first)), outside)
        try await Task.sleep(for: .seconds(1))
        #expect(names == ["one.txt"])
    }

    @Test func aFilePutBackOnTheShelfStays() async throws {
        store.shelve([try file("one.txt")])
        let window = try await openShelf()
        try await mouse(middle(of: try #require(areas(in: window.contentView).first)), outside, tile(2))
        try await Task.sleep(for: .seconds(1))
        #expect(names == ["one.txt"])
        #expect(target.dropped == [])
        #expect(layout(store) == "A B")
    }

    @Test func draggingTheShelfMovesTheDock() async throws {
        store.shelve([try file("one.txt")])
        try await mouse(tile(2), outside)
        #expect(dockDrags > 0)
        #expect(names == ["one.txt"] && target.dropped == [])
        #expect(!folders.isOpen)
    }
}

/// Offers a copy, as Finder does.
private final class PlainSource: NSObject, NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .link, .generic]
    }
}

/// Notes the files that are dropped on it and what may be done with them.
private final class DropTarget: NSView {
    var accepts = true
    var offered: NSDragOperation?
    var dropped: [[String]] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemTeal.setFill()
        bounds.fill()
    }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        offered = info.draggingSourceOperationMask
        return accepts ? .copy : []
    }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        dropped.append(urls.map(\.path))
        return true
    }
}
