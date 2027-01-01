import AppKit

extension NSMenu {
    /// Undoes an accidental quit. Shown in the dock's own menu and the menu bar icon's, only while there is an app to reopen.
    @MainActor func addReopen(of store: DockStore) {
        guard let app = store.reopenable else { return }
        addButton("Reopen \(app.name)") { store.open(app) }
        addLine()
    }
}

extension NSMenu {
    /// Every widget Moor has. Shown in the dock's own menu and the menu bar icon's.
    @MainActor func addWidgets(to store: DockStore) {
        addSubmenu("Add Widget") { menu in
            menu.addButton("Clock") { store.add([DockItem(kind: .clock)]) }
            menu.addButton("Battery") { store.add([DockItem(kind: .battery)]) }
            menu.addButton("Stock…") { StockPrompt.add(to: store) }
        }
    }
}

/// The right-click menus for tiles, on the dock or inside a folder.
@MainActor
enum ItemMenu {
    /// For a pinned tile.
    static func fill(_ menu: NSMenu, for item: DockItem, in store: DockStore) {
        let isInFolder = store.active.folder(holding: item.id) != nil
        let movesVertically = store.config.isVertical && !isInFolder

        addCommands(to: menu, for: item, in: store)
        if item.kind == .file, let path = item.target {
            menu.addButton("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            menu.addLine()
        }
        if item.kind == .folder {
            menu.addButton("Rename Folder…") { FolderPrompt.rename(item, in: store) }
            menu.addButton("Ungroup") { store.ungroup(item) }
            menu.addLine()
        }
        if item.canGoInFolder {
            addFolders(to: menu, title: "Move to Folder", for: item, in: store)
            if isInFolder {
                menu.addButton("Move Out of Folder") { store.moveOutOfFolder(item) }
            }
            menu.addLine()
        }
        menu.addButton(movesVertically ? "Move Up" : "Move Left", isEnabled: store.canMove(item, by: -1)) {
            store.move(item, by: -1)
        }
        menu.addButton(movesVertically ? "Move Down" : "Move Right", isEnabled: store.canMove(item, by: 1)) {
            store.move(item, by: 1)
        }
        menu.addLine()
        if item.kind == .stock {
            menu.addButton("Change Stock Key…") { StockPrompt.changeKey(in: store) }
            menu.addLine()
        }
        if item.kind == .divider {
            menu.addColors("Divider Color", presets: DockColor.dividerPresets, current: item.color,
                           pick: { store.setColor($0, of: item) },
                           pickCustom: { CustomColorPicker.shared.pickColor(of: item, in: store) })
            menu.addLine()
        }
        if item.kind != .divider && !isInFolder {
            menu.addButton(movesVertically ? "Add Divider Above" : "Add Divider to the Left") {
                store.addDivider(.before, item)
            }
            menu.addButton(movesVertically ? "Add Divider Below" : "Add Divider to the Right") {
                store.addDivider(.after, item)
            }
            menu.addLine()
        }
        if item.kind == .folder {
            menu.addButton("Remove from Dock") { FolderPrompt.remove(item, from: store) }
        } else {
            menu.addButton(item.kind == .divider ? "Remove Divider" : "Remove from Dock") { store.remove(item) }
        }
        addQuit(to: menu, for: item, in: store)
    }

    /// For an open app that is not pinned.
    static func fill(_ menu: NSMenu, forOpenApp item: DockItem, in store: DockStore) {
        addCommands(to: menu, for: item, in: store)
        menu.addButton("Keep in Dock") { store.add([item]) }
        addFolders(to: menu, title: "Keep in Folder", for: item, in: store)
        addQuit(to: menu, for: item, in: store)
    }

    /// What the open app itself offers for making something new, such as New Tab, and the profiles of a browser.
    private static func addCommands(to menu: NSMenu, for item: DockItem, in store: DockStore) {
        guard item.isApp, let process = store.processes(of: item).first else { return }
        let commands = AppMenuBar.commands(of: process)
        add(commands.new, to: menu) { AppMenuBar.pick($0, in: process) }
        add(commands.profiles, to: menu) { AppMenuBar.pick($0, in: process) }
    }

    /// Adds a group of commands with a line after it.
    static func add(_ commands: [AppCommand], to menu: NSMenu, pick: @escaping (AppCommand) -> Void) {
        guard !commands.isEmpty else { return }
        for command in commands {
            if command.children.isEmpty {
                menu.addButton(command.title, isOn: command.isOn) { pick(command) }
            } else {
                menu.addSubmenu(command.title) { menu in
                    for child in command.children where !child.title.isEmpty {
                        menu.addButton(child.title, isOn: child.isOn) { pick(child) }
                    }
                }
            }
        }
        menu.addLine()
    }

    /// Lists the folders an item can go in, with a new one at the end.
    private static func addFolders(to menu: NSMenu, title: String, for item: DockItem, in store: DockStore) {
        let current = store.active.folder(holding: item.id)?.id
        let others = store.active.folders.filter { $0.id != current }
        menu.addSubmenu(title) { menu in
            for folder in others {
                menu.addButton(folder.name) { store.put([item], in: folder) }
            }
            if !others.isEmpty { menu.addLine() }
            menu.addButton("New Folder…") { FolderPrompt.create(in: store, holding: item) }
        }
    }

    /// Holding Option turns Quit into Force Quit, as in Apple's Dock.
    private static func addQuit(to menu: NSMenu, for item: DockItem, in store: DockStore) {
        guard store.canQuit(item) else { return }
        menu.addLine()
        menu.addButton("Quit") { store.quit(item) }
        let force = menu.addButton("Force Quit") { store.quit(item, force: true) }
        force.isAlternate = true
        force.keyEquivalentModifierMask = .option
    }
}

/// The questions Moor asks about folders.
@MainActor
enum FolderPrompt {
    static func create(in store: DockStore, holding item: DockItem? = nil) {
        if let name = AppControl.ask("Name the new folder", value: "Folder", button: "Create") {
            store.addFolder(named: name, holding: item)
        }
    }

    static func rename(_ folder: DockItem, in store: DockStore) {
        if let name = AppControl.ask("Rename this folder", value: folder.name, button: "Rename") {
            store.renameFolder(folder, to: name)
        }
    }

    static func remove(_ folder: DockItem, from store: DockStore) {
        guard folder.items?.isEmpty == false else { return store.remove(folder) }
        let alert = NSAlert()
        alert.messageText = "Remove “\(folder.name)” and everything in it from the dock?"
        alert.informativeText = "Your apps and files are not touched. To keep them in the dock, choose Ungroup instead."
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { store.remove(folder) }
    }
}
