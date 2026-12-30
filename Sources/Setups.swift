import AppKit

extension NSMenu {
    /// Switches between setups and changes them, in the dock's own menu. The menu bar icon has the same choices.
    @MainActor func addSetups(of store: DockStore) {
        addSubmenu("Setups") { menu in
            for (index, setup) in store.config.setups.enumerated() {
                menu.addButton(setup.name, isOn: index == store.config.activeIndex) { store.activate(index) }
            }
            menu.addLine()
            menu.addButton("New Setup…") { SetupPrompt.create(in: store) }
            menu.addButton("Rename “\(store.active.name)”…") { SetupPrompt.rename(in: store) }
            if store.config.setups.count > 1 {
                menu.addButton("Delete “\(store.active.name)”…") { SetupPrompt.delete(from: store) }
            }
        }
    }
}

/// The questions Moor asks about setups. Another one can become active while a question is open.
@MainActor
enum SetupPrompt {
    static func create(in store: DockStore) {
        if let name = AppControl.ask("Name the new setup", button: "Create") { store.addSetup(named: name) }
    }

    static func rename(in store: DockStore) {
        let setup = store.active
        if let name = AppControl.ask("Rename this setup", value: setup.name, button: "Rename") {
            store.rename(setup, to: name)
        }
    }

    static func delete(from store: DockStore) {
        let setup = store.active
        let alert = NSAlert()
        alert.messageText = "Delete “\(setup.name)”?"
        alert.informativeText = "This removes the setup from Moor. Your apps and files are not touched."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { store.delete(setup) }
    }
}
