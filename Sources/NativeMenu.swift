import AppKit
import SwiftUI

// Moor builds its right-click menus itself, each time one opens. SwiftUI's own `contextMenu` and `Menu` keep every menu
// in memory from the first right-click until the app quits. Building them here saves 5 to 7 MB.

extension NSMenu {
    convenience init(_ fill: (NSMenu) -> Void) {
        self.init(title: "")
        autoenablesItems = false
        fill(self)
    }

    @discardableResult
    func addButton(_ title: String, isOn: Bool = false, isEnabled: Bool = true, image: NSImage? = nil,
                   action: @escaping () -> Void) -> NSMenuItem {
        let item = ActionItem(title, action: action)
        item.state = isOn ? .on : .off
        item.isEnabled = isEnabled
        item.image = image
        addItem(item)
        return item
    }

    /// Text that cannot be picked, so it shows greyed out.
    func addNote(_ text: String) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    func addLine() { addItem(.separator()) }

    func addSubmenu(_ title: String, _ fill: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = NSMenu(fill)
        addItem(item)
    }
}

extension NSMenu {
    /// Never shown. Without it, Command-V and the like do nothing in the text boxes of Moor's questions.
    static var editing: NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let bar = NSMenu()
        bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return bar
    }
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(pick), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Not used") }

    @objc private func pick() { run() }
}

/// Marks the area a menu belongs to. It never takes clicks itself. The window's hosting view looks it up instead.
final class MenuArea: NSView {
    var build: () -> NSMenu = { NSMenu() }
    /// Also opens on a plain click, as a menu button does.
    var opensOnClick = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Opens the menu below the area, or wherever there is room for it.
    func open() {
        build().popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : -4), in: self)
    }
}

extension NSView {
    /// The smallest marked area under the pointer, so a tile's menu goes before that of the dock behind it.
    func menuArea(at event: NSEvent) -> MenuArea? {
        var best: MenuArea?
        func look(in view: NSView) {
            if let area = view as? MenuArea, area.bounds.contains(area.convert(event.locationInWindow, from: nil)),
               best.map({ area.bounds.width * area.bounds.height < $0.bounds.width * $0.bounds.height }) ?? true {
                best = area
            }
            view.subviews.forEach(look)
        }
        look(in: self)
        return best
    }
}

/// A hosting view that opens the menus marked in it. It also lets the first click count, although Moor is never the
/// active app.
class MenuHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        guard let area = menuArea(at: event) else { return super.rightMouseDown(with: event) }
        NSMenu.popUpContextMenu(area.build(), with: event, for: self)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        if let area = menuArea(at: event), area.opensOnClick { return area.open() }
        super.mouseDown(with: event)
    }
}

/// Finds a menu's area again, to open it without the mouse.
@MainActor
final class MenuSpot {
    weak var area: MenuArea?
    func open() { area?.open() }
}

private struct MenuAreaView: NSViewRepresentable {
    let spot: MenuSpot
    let opensOnClick: Bool
    let build: () -> NSMenu

    func makeNSView(context: Context) -> MenuArea { MenuArea() }

    func updateNSView(_ area: MenuArea, context: Context) {
        area.build = build
        area.opensOnClick = opensOnClick
        spot.area = area
    }
}

private struct NativeMenu: ViewModifier {
    let build: () -> NSMenu
    @ViewState private var spot = MenuSpot()

    func body(content: Content) -> some View {
        content
            .background(MenuAreaView(spot: spot, opensOnClick: false, build: build).allowsHitTesting(false))
            // For VoiceOver.
            .accessibilityAction(.showMenu) { spot.open() }
    }
}

extension View {
    /// A right-click menu that exists only while it is open. Works inside a `MenuHostingView`.
    func nativeMenu(_ fill: @escaping (NSMenu) -> Void) -> some View { modifier(NativeMenu { NSMenu(fill) }) }
}

/// A button that opens a menu.
struct MenuButton<Label: View>: View {
    let fill: (NSMenu) -> Void
    @ViewBuilder let label: Label
    @ViewState private var spot = MenuSpot()

    var body: some View {
        // The hosting view opens the menu when the mouse goes down. A SwiftUI button would open it again on the way up.
        label
            .background(MenuAreaView(spot: spot, opensOnClick: true) { NSMenu(fill) }.allowsHitTesting(false))
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { spot.open() }
    }
}
