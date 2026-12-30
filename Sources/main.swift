import AppKit

enum AppControl {
    /// Homebrew deletes the running version's folder on an upgrade, so reopen through its link to the installed version.
    private static var pathToReopen: String {
        let path = Bundle.main.bundlePath
        guard let cellar = path.range(of: "/Cellar/moor/") else { return path }
        let linked = path[..<cellar.lowerBound] + "/opt/moor/Moor.app"
        return FileManager.default.fileExists(atPath: String(linked)) ? String(linked) : path
    }

    @MainActor static func restart() { quit(andOpen: pathToReopen) }

    /// Hands over to a small helper that waits for this copy to quit, so two docks never show at once.
    @MainActor static func quit(andOpen path: String) {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$2\"",
                            "sh", String(ProcessInfo.processInfo.processIdentifier), path]
        do {
            try helper.run()
            NSApp.terminate(nil)
        } catch {
            NSSound.beep()
        }
    }

    /// Asks for a line of text. Nil means it was cancelled or left empty.
    @MainActor static func ask(_ title: String, value: String = "", button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Read only once other copies have quit, because each one saves the whole file.
    private lazy var store = DockStore()
    private var dock: DockPanelController?
    private var hotKeys: HotKeys?
    private var badges: BadgeWatcher?
    private var battery: BatteryWatcher?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            // A copy that does not quit is no reason to show no dock.
            try? await Installer.quitOthers(olderOnly: true)
            showDock()
        }
    }

    private func showDock() {
        dock = DockPanelController(store: store)
        badges = BadgeWatcher(store: store)
        battery = BatteryWatcher(store: store)
        // Listens from the start, because Music only announces a song when it changes.
        _ = MusicAnnouncements.shared
        hotKeys = HotKeys { [store] index in store.activate(index) }

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "dock.rectangle",
                                       accessibilityDescription: "Moor")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        statusItem = status
    }

    // MARK: Menu bar menu

    /// Built each time it opens, so the ticks always match the current settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        for (index, setup) in store.config.setups.enumerated() {
            let item = add(setup.name, #selector(pickSetup(_:)), to: menu)
            item.tag = index
            item.state = index == store.config.activeIndex ? .on : .off
            if index < 9 {
                item.keyEquivalent = "\(index + 1)"
                item.keyEquivalentModifierMask = [.control, .option]
            }
        }
        menu.addItem(.separator())
        add("New Setup…", #selector(newSetup), to: menu)
        add("Rename “\(store.active.name)”…", #selector(renameSetup), to: menu)
        if store.config.setups.count > 1 {
            add("Delete “\(store.active.name)”…", #selector(deleteSetup), to: menu)
        }

        menu.addItem(.separator())
        let addMenu = submenu("Add to Dock", in: menu)
        add("App, File or Folder…", #selector(addFiles), to: addMenu)
        add("Link…", #selector(addLink), to: addMenu)
        addMenu.addItem(.separator())
        add("New Folder…", #selector(newFolder), to: addMenu)
        for (title, kind) in [("Divider", DockItem.Kind.divider), ("Clock", .clock), ("Battery", .battery)] {
            add(title, #selector(addWidget(_:)), to: addMenu).representedObject = kind.rawValue
        }

        let position = submenu("Position", in: menu)
        for edge in DockEdge.allCases {
            let item = add(edge.rawValue.capitalized, #selector(setEdge(_:)), to: position)
            item.representedObject = edge.rawValue
            item.state = store.config.position == nil && edge == store.config.edge ? .on : .off
        }
        position.addItem(.separator())
        for (title, vertical) in [("Horizontal", false), ("Vertical", true)] {
            let item = add(title, #selector(setDirection(_:)), to: position)
            item.representedObject = vertical
            item.state = vertical == store.config.isVertical ? .on : .off
        }
        position.addItem(.separator())
        // No action, so it shows as a greyed-out hint.
        position.addItem(NSMenuItem(title: "Or drag the dock anywhere", action: nil, keyEquivalent: ""))
        let sizes = submenu("Dock Size", in: menu)
        for (title, size) in DockConfig.sizes {
            let item = add(title, #selector(setSize(_:)), to: sizes)
            item.representedObject = size
            item.state = size == store.config.iconSize ? .on : .off
        }
        add("Magnify Icons", #selector(toggleMagnification), to: menu).state =
            store.config.magnifies ? .on : .off
        let colors = submenu("Background Color", in: menu)
        add("Default", #selector(setBackground(_:)), to: colors).state =
            store.config.background == nil ? .on : .off
        colors.addItem(.separator())
        for (index, preset) in DockColor.presets.enumerated() {
            let item = add(preset.name, #selector(setBackground(_:)), to: colors)
            item.representedObject = index
            item.image = preset.color.swatch
            item.state = store.config.background == preset.color ? .on : .off
        }
        colors.addItem(.separator())
        add("Custom…", #selector(pickBackground), to: colors).state = store.hasCustomBackground ? .on : .off
        let transparencies = submenu("Transparency", in: menu)
        for (title, value) in DockConfig.transparencies {
            let item = add(title, #selector(setTransparency(_:)), to: transparencies)
            item.representedObject = value
            item.state = value == store.config.transparency ?? 0 ? .on : .off
        }
        add("Show Open Apps", #selector(toggleRunningApps), to: menu).state =
            store.config.showRunningApps ? .on : .off
        add("Show Notification Counts", #selector(toggleBadges), to: menu).state =
            store.config.showsBadges ? .on : .off
        if PreviewAccess.isSupported {
            add("Show Window Previews", #selector(togglePreviews), to: menu).state =
                store.config.showsPreviews ? .on : .off
        }
        add("Show Now Playing", #selector(toggleNowPlaying), to: menu).state =
            store.config.showsNowPlaying ? .on : .off
        if !PreviewAccess.canPickWindows {
            add("Allow App Shortcuts…", #selector(allowShortcuts), to: menu)
        }
        add("Hide Automatically", #selector(toggleAutoHide), to: menu).state =
            store.config.autoHide ? .on : .off

        menu.addItem(.separator())
        add(Updater.title, #selector(update), to: menu)
        add("Restart Moor", #selector(restart), to: menu)
        add("Quit Moor", #selector(quit), to: menu)
        menu.addItem(.separator())
        add(Sponsor.title, #selector(sponsor), to: menu)
        menu.addItem(NSMenuItem(title: Version.label, action: nil, keyEquivalent: ""))
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    private func submenu(_ title: String, in menu: NSMenu) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let child = NSMenu(title: title)
        item.submenu = child
        menu.addItem(item)
        return child
    }

    // MARK: Actions

    @objc private func pickSetup(_ sender: NSMenuItem) { store.activate(sender.tag) }

    @objc private func newSetup() { SetupPrompt.create(in: store) }

    @objc private func renameSetup() { SetupPrompt.rename(in: store) }

    @objc private func deleteSetup() { SetupPrompt.delete(from: store) }

    @objc private func addFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { store.add(panel.urls.map(DockItem.from)) }
    }

    @objc private func addLink() {
        guard var text = AppControl.ask("Add a link", value: "https://", button: "Add") else { return }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host != nil else { return NSSound.beep() }
        store.add([DockItem(kind: .link, target: url.absoluteString)])
    }

    @objc private func sponsor() { Sponsor.open() }

    @objc private func newFolder() { FolderPrompt.create(in: store) }

    @objc private func addWidget(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = DockItem.Kind(rawValue: raw) else { return }
        store.add([DockItem(kind: kind)])
    }

    @objc private func setEdge(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let edge = DockEdge(rawValue: raw) else { return }
        store.update {
            $0.edge = edge
            $0.position = nil
            $0.vertical = nil
        }
    }

    @objc private func setDirection(_ sender: NSMenuItem) {
        guard let vertical = sender.representedObject as? Bool else { return }
        store.update { $0.vertical = vertical }
    }

    @objc private func setSize(_ sender: NSMenuItem) {
        guard let size = sender.representedObject as? Double else { return }
        store.update { $0.iconSize = size }
    }

    @objc private func toggleMagnification() { store.update { $0.magnification = !$0.magnifies } }

    @objc private func setTransparency(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        store.update { $0.transparency = value }
    }

    /// The menu item holds the number of its preset, or nothing for the default.
    @objc private func setBackground(_ sender: NSMenuItem) {
        store.setBackground((sender.representedObject as? Int).map { DockColor.presets[$0].color })
    }

    @objc private func pickBackground() { CustomColorPicker.shared.pickBackground(of: store) }

    @objc private func toggleAutoHide() { store.update { $0.autoHide.toggle() } }

    @objc private func toggleBadges() { store.toggleBadges() }

    @objc private func togglePreviews() { store.togglePreviews() }

    @objc private func toggleNowPlaying() { store.update { $0.nowPlaying = !$0.showsNowPlaying } }

    @objc private func allowShortcuts() { PreviewAccess.requestAccessibility() }

    @objc private func toggleRunningApps() { store.update { $0.showRunningApps.toggle() } }

    @objc private func update() { Updater.run() }

    @objc private func restart() { AppControl.restart() }

    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
// Top-level code runs on the main thread. Kept global because NSApplication holds its delegate weakly.
let delegate = MainActor.assumeIsolated { () -> any NSApplicationDelegate in
    if Installer.isNeeded() { return InstallerDelegate() }
    return AppDelegate()
}
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.mainMenu = .editing
app.run()
