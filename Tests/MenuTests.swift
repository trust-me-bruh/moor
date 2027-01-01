import AppKit
import Testing
@testable import Moor

/// Spells out a menu's titles, such as "Keep in Dock, Keep in Folder [New Folder…], -, Quit".
func titles(_ menu: NSMenu) -> String {
    menu.items.map { item in
        if item.isSeparatorItem { return "-" }
        return item.submenu.map { "\(item.title) [\(titles($0))]" } ?? item.title
    }.joined(separator: ", ")
}

@MainActor func pick(_ title: String, in menu: NSMenu) throws {
    // Menus send their actions through the app.
    _ = NSApplication.shared
    let index = menu.indexOfItem(withTitle: title)
    try #require(index >= 0)
    menu.performActionForItem(at: index)
}

@MainActor struct ItemMenuTests {
    let settings = try! SettingsFolder()

    private func menu(for item: DockItem, in store: DockStore) -> NSMenu { NSMenu { ItemMenu.fill($0, for: item, in: store) } }

    @Test func aTileHasItsChoices() {
        let a = app("A")
        let store = settings.store([a, app("B"), folder("F", [])])
        #expect(titles(menu(for: a, in: store)) == """
            Show in Finder, -, Move to Folder [F, -, New Folder…], -, Move Left, Move Right, -, \
            Add Divider to the Left, Add Divider to the Right, -, Remove from Dock
            """)
    }

    @Test func choicesThatDoNothingAreOff() {
        let a = app("A")
        let menu = menu(for: a, in: settings.store([a, app("B")]))
        #expect(menu.item(withTitle: "Move Left")?.isEnabled == false)
        #expect(menu.item(withTitle: "Move Right")?.isEnabled == true)
    }

    @Test func pickingAChoiceDoesIt() throws {
        let a = app("A")
        let store = settings.store([a, app("B"), folder("F", [])])
        try pick("Move Right", in: menu(for: a, in: store))
        #expect(layout(store) == "B A [F: ]")
        try pick("F", in: try #require(menu(for: a, in: store).item(withTitle: "Move to Folder")?.submenu))
        #expect(layout(store) == "B [F: A]")
        try pick("Move Out of Folder", in: menu(for: a, in: store))
        #expect(layout(store) == "B [F: ] A")
    }

    @Test func dividerColorsShowWhichIsPicked() throws {
        let divider = DockItem(kind: .divider)
        let store = settings.store([app("A"), divider])
        func colors() throws -> NSMenu {
            try #require(menu(for: store.active.items[1], in: store).item(withTitle: "Divider Color")?.submenu)
        }
        #expect(try colors().item(withTitle: "Default")?.state == .on)
        try pick("Blue", in: colors())
        #expect(try colors().items.filter { $0.state == .on }.map(\.title) == ["Blue"])
    }
}

/// The menu that a click opened, and how many did.
private final class Opened: @unchecked Sendable {
    var titles = ""
    var count = 0
    weak var menu: NSMenu?
}

/// Opens menus on the real dock with real clicks, so these run on GitHub only.
/// They start the app itself, which upsets the other clicking tests, so test.sh runs them in a process of their own.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil,
                                        "Shows a dock on the screen, so it only runs on GitHub"))
final class MenuClickTests {
    let settings: SettingsFolder
    private var dock: DockPanelController?
    private var window: NSWindow?
    private var folders: FolderPopover?
    private var store: DockStore?
    private var launched = 0

    init() throws { settings = try SettingsFolder() }

    deinit { MainActor.assumeIsolated { window?.close() } }

    /// Two icons, a folder and the menu button.
    private func open() async throws -> NSWindow {
        _ = NSApplication.shared
        _ = Self.startApp
        let store = settings.store([app("A"), app("B"), folder("F", [app("X")])])
        self.store = store
        let previews = PreviewPopover(store: store)
        let folders = FolderPopover(store: store, previews: previews)
        self.folders = folders
        var view = DockView(store: store, folders: folders, previews: previews, magnifier: Magnifier())
        view.onOpen = { [weak self] _ in self?.launched += 1 }
        let host = DockHostingView(rootView: view)
        let window = NSPanel(contentRect: NSRect(origin: NSPoint(x: 200, y: 200), size: host.fittingSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        try await Task.sleep(for: .seconds(0.3))
        return window
    }

    /// Clicks, notes the menu that opens and closes it again.
    private func menu(at x: CGFloat, _ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) async throws -> Opened {
        let window = try #require(window)
        let opened = Opened()
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil,
                                                              queue: nil) { note in
            guard let menu = note.object as? NSMenu else { return }
            opened.count += 1
            opened.titles = titles(menu)
            opened.menu = menu
            let timer = Timer(timeInterval: 0.2, repeats: false) { _ in opened.menu?.cancelTracking() }
            RunLoop.main.add(timer, forMode: .common)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let up: NSEvent.EventType = type == .rightMouseDown ? .rightMouseUp : .leftMouseUp
        let events = try [type, up].map { type in
            try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: window.frame.height / 2), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // Not straight from the test, because nothing else on the main actor could run while the menu is open.
        Self.fromRunLoop { events.forEach(window.sendEvent) }
        try await Task.sleep(for: .seconds(0.8))
        #expect(opened.count == 1)
        #expect(launched == 0)
        return opened
    }

    private static func fromRunLoop(_ body: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: 0, repeats: false) { _ in MainActor.assumeIsolated { body() } }
        RunLoop.main.add(timer, forMode: .default)
    }

    /// Runs the app as Moor does. Without that, closing a menu ends the test process's main loop and the process quits,
    /// with no error and the other tests not run. It keeps running for the rest of this suite.
    private static let startApp: Void = fromRunLoop { NSApp.run() }

    private func icon(_ index: Int) -> CGFloat { DockView.padding + 24 + CGFloat(index) * 56 }

    @Test func aRightClickOpensTheTilesMenu() async throws {
        _ = try await open()
        #expect(try await menu(at: icon(0), .rightMouseDown).titles.hasPrefix("Show in Finder"))
        #expect(try await menu(at: icon(2), .rightMouseDown).titles.hasPrefix("Rename Folder…"))
    }

    @Test func aControlClickDoesTheSame() async throws {
        _ = try await open()
        #expect(try await menu(at: icon(1), .leftMouseDown, .control).titles.hasPrefix("Show in Finder"))
    }

    @Test func theRestOfTheDockOpensItsOwnMenu() async throws {
        let window = try await open()
        #expect(try await menu(at: 3, .rightMouseDown).titles.hasPrefix("Setups"))
        let dots = try await menu(at: window.frame.width - DockView.padding - 9, .leftMouseDown).titles
        #expect(dots.hasPrefix("Setups"))
        #expect(dots.contains("Update Moor…, Restart Moor"))
    }

    /// Offered only while there is a permission to ask for.
    @Test func offersToAllowAppShortcuts() async throws {
        _ = try await open()
        let shown = try await menu(at: 3, .rightMouseDown).titles
        #expect(shown.contains("Allow App Shortcuts…") == !AXIsProcessTrusted())
    }

    /// Menus used to stay in memory for as long as Moor ran.
    @Test func menusAreFreedAfterUse() async throws {
        _ = try await open()
        let opened = try await menu(at: icon(0), .rightMouseDown)
        #expect(!opened.titles.isEmpty)
        // macOS holds on to the last menu, so look at the one before it.
        _ = try await menu(at: icon(1), .rightMouseDown)
        #expect(opened.menu == nil)
    }

    private func folderContents(in view: NSView) -> NSView? {
        if view is MenuHostingView<FolderContents> { return view }
        return view.subviews.lazy.compactMap(folderContents).first
    }

    /// Its contents stay until it has faded out.
    @Test func aClosedFolderIsFreed() async throws {
        let window = try await open()
        let folders = try #require(folders)
        folders.toggle(try #require(store?.active.folders.first), from: try #require(window.contentView))
        try await Task.sleep(for: .seconds(0.6))
        weak var shown: NSView?
        shown = NSApp.windows.lazy.compactMap { $0.contentView.flatMap(self.folderContents) }.first
        #expect(shown != nil)
        folders.close()
        try await Task.sleep(for: .seconds(1.5))
        #expect(shown == nil)
        #expect(!folders.isOpen)
    }

    // MARK: Questions

    private func button(_ title: String, in view: NSView?) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        return view?.subviews.lazy.compactMap { self.button(title, in: $0) }.first
    }

    /// Asks a question, does something while it is open, and then clicks one of its buttons.
    private func answer(_ title: String, after change: @escaping @MainActor (NSWindow) -> Void,
                        _ ask: @escaping @MainActor () -> Void) async throws {
        _ = NSApplication.shared
        _ = Self.startApp
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = .editing
        var isDone = false
        var waits = 0
        let timer = Timer(timeInterval: 0.5, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard let window = NSApp.modalWindow else { return }
                // Keys reach only the key window, and a busy Mac can take a moment to make it that.
                waits += 1
                guard window.isKeyWindow || waits > 10 else { return }
                timer.invalidate()
                change(window)
                if let button = self.button(title, in: window.contentView) { button.performClick(nil) } else { NSApp.abortModal() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        Self.fromRunLoop {
            ask()
            isDone = true
        }
        for _ in 0..<100 where !isDone { try await Task.sleep(for: .seconds(0.1)) }
        try #require(isDone)
    }

    /// Control-Option-1 to 9 still switch setups while a question is open.
    @Test func changesTheSetupItAskedAbout() async throws {
        let store = settings.store([app("A")])
        store.update { $0.setups.append(Setup(name: "Other", items: [])) }
        try await answer("Rename", after: { _ in store.activate(1) }) { SetupPrompt.rename(in: store) }
        #expect(store.config.setups.map(\.name) == ["Test", "Other"])
        store.activate(0)
        try await answer("Delete", after: { _ in store.activate(1) }) { SetupPrompt.delete(from: store) }
        #expect(store.config.setups.map(\.name) == ["Other"])
    }

    @Test func pastesIntoAQuestion() async throws {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("https://example.com/page", forType: .string)
        var text: String?
        try await answer("Add", after: { window in
            for key in ["a", "v"] {
                guard let press = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                    isARepeat: false, keyCode: key == "a" ? 0 : 9) else { continue }
                NSApp.sendEvent(press)
            }
        }) { text = AppControl.ask("Add a link", value: "https://", button: "Add") }
        #expect(text == "https://example.com/page")
    }
}
