import AppKit
import SwiftUI

/// Switches between setups and changes them, in the dock's own menu. The menu bar icon has the same choices.
struct SetupMenu: View {
    @ObservedObject var store: DockStore

    var body: some View {
        Menu("Setups") {
            ForEach(Array(store.config.setups.enumerated()), id: \.element.id) { index, setup in
                Toggle(setup.name, isOn: Binding(get: { index == store.config.activeIndex },
                                                 set: { _ in store.activate(index) }))
            }
            Divider()
            Button("New Setup…") { SetupPrompt.create(in: store) }
            Button("Rename “\(store.active.name)”…") { SetupPrompt.rename(in: store) }
            if store.config.setups.count > 1 {
                Button("Delete “\(store.active.name)”…") { SetupPrompt.delete(from: store) }
            }
        }
    }
}

/// The questions Moor asks about setups.
@MainActor
enum SetupPrompt {
    static func create(in store: DockStore) {
        if let name = AppControl.ask("Name the new setup", button: "Create") { store.addSetup(named: name) }
    }

    static func rename(in store: DockStore) {
        if let name = AppControl.ask("Rename this setup", value: store.active.name, button: "Rename") {
            store.renameActive(to: name)
        }
    }

    static func delete(from store: DockStore) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(store.active.name)”?"
        alert.informativeText = "This removes the setup from Moor. Your apps and files are not touched."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { store.deleteActive() }
    }
}
