import AppKit
import SwiftUI

/// The right-click menu for a pinned tile, on the dock or inside a folder.
struct ItemMenu: View {
    @ObservedObject var store: DockStore
    let item: DockItem

    private var isInFolder: Bool { store.active.folder(holding: item.id) != nil }
    private var movesVertically: Bool { store.config.isVertical && !isInFolder }

    var body: some View {
        if item.kind == .file, let path = item.target {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            Divider()
        }
        if item.kind == .folder {
            Button("Rename Folder…") { FolderPrompt.rename(item, in: store) }
            Button("Ungroup") { store.ungroup(item) }
            Divider()
        }
        if item.canGoInFolder {
            FolderPicker(store: store, item: item, title: "Move to Folder")
            if isInFolder {
                Button("Move Out of Folder") { store.moveOutOfFolder(item) }
            }
            Divider()
        }
        Button(movesVertically ? "Move Up" : "Move Left") { store.move(item, by: -1) }
            .disabled(!store.canMove(item, by: -1))
        Button(movesVertically ? "Move Down" : "Move Right") { store.move(item, by: 1) }
            .disabled(!store.canMove(item, by: 1))
        Divider()
        if item.kind == .divider {
            ColorMenu(title: "Divider Color", presets: DockColor.dividerPresets, current: item.color,
                      pick: { store.setColor($0, of: item) },
                      pickCustom: { CustomColorPicker.shared.pickColor(of: item, in: store) })
            Divider()
        }
        if item.kind != .divider && !isInFolder {
            Button(movesVertically ? "Add Divider Above" : "Add Divider to the Left") {
                store.addDivider(.before, item)
            }
            Button(movesVertically ? "Add Divider Below" : "Add Divider to the Right") {
                store.addDivider(.after, item)
            }
            Divider()
        }
        if item.kind == .folder {
            Button("Remove from Dock") { FolderPrompt.remove(item, from: store) }
        } else {
            Button(item.kind == .divider ? "Remove Divider" : "Remove from Dock") { store.remove(item) }
        }
        QuitButtons(store: store, item: item)
    }
}

/// Lists the folders an item can go in, with a new one at the end.
struct FolderPicker: View {
    @ObservedObject var store: DockStore
    let item: DockItem
    let title: String

    var body: some View {
        let current = store.active.folder(holding: item.id)?.id
        let others = store.active.folders.filter { $0.id != current }
        Menu(title) {
            ForEach(others) { folder in
                Button(folder.name) { store.put([item], in: folder) }
            }
            if !others.isEmpty { Divider() }
            Button("New Folder…") { FolderPrompt.create(in: store, holding: item) }
        }
    }
}

/// Holding Option turns Quit into Force Quit, as in Apple's Dock. SwiftUI can do that from macOS 15.
struct QuitButtons: View {
    @ObservedObject var store: DockStore
    let item: DockItem

    var body: some View {
        if store.canQuit(item) {
            Divider()
            if #available(macOS 15, *) {
                Button("Quit") { store.quit(item) }
                    .modifierKeyAlternate(.option) {
                        Button("Force Quit") { store.quit(item, force: true) }
                    }
            } else {
                Button("Quit") { store.quit(item) }
            }
        }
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
