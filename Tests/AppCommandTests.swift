import AppKit
import Testing
@testable import Moor

/// Which entries of another app's menus a tile offers.
@MainActor struct AppCommandTests {
    private func names(_ commands: [AppCommand]) -> [String] { commands.map(\.title) }

    @Test func offersWhatMakesSomethingNew() {
        let file = [
            AppCommand(title: "New Tab", key: "T"),
            AppCommand(title: "New Window", key: "N"),
            AppCommand(title: "New Incognito Window", key: "N", modifiers: 1),
            AppCommand(title: "Reopen Closed Tab", key: "T", modifiers: 1),
            AppCommand(title: "Open File…", key: "O"),
            AppCommand(title: "New Tab Group", key: "N", modifiers: 4, isEnabled: false),
            AppCommand(title: "Without Command", key: "N", modifiers: 8),
            AppCommand(title: ""),
        ]
        #expect(names(AppCommand.new(in: file)) == ["New Tab", "New Window", "New Incognito Window"])
    }

    @Test func keepsSubmenusThatMakeSomethingNew() {
        let file = [
            AppCommand(title: "New Window", children: [
                AppCommand(title: "Basic", key: "N"), AppCommand(title: "Grass"),
            ]),
            AppCommand(title: "Share", children: [AppCommand(title: "Mail")]),
        ]
        #expect(names(AppCommand.new(in: file)) == ["New Window"])
    }

    @Test func listsOnlyThePeopleInAProfilesMenu() {
        let id = AppCommand.profileIdentifier
        let menu = [
            AppCommand(title: "Home", identifier: id, isOn: true), AppCommand(title: "Work", identifier: id),
            AppCommand(title: ""), AppCommand(title: "Add Profile…", identifier: "commandDispatch:"),
        ]
        #expect(names(AppCommand.profiles(in: menu)) == ["Home", "Work"])
    }

    @Test func ticksTheProfileInUse() {
        let menu = NSMenu {
            ItemMenu.add([AppCommand(title: "Home", isOn: true), AppCommand(title: "Work")], to: $0) { _ in }
        }
        #expect(menu.items.filter { $0.state == .on }.map(\.title) == ["Home"])
    }

    @Test func pickingACommandPassesItOn() throws {
        _ = NSApplication.shared
        var picked: [String] = []
        let menu = NSMenu {
            ItemMenu.add([
                AppCommand(title: "New Tab"),
                AppCommand(title: "New Window", children: [AppCommand(title: "Basic"), AppCommand(title: "")]),
            ], to: $0) { picked.append($0.title) }
            ItemMenu.add([], to: $0) { _ in }
        }
        #expect(menu.items.map(\.title) == ["New Tab", "New Window", ""])
        let windows = try #require(menu.item(at: 1)?.submenu)
        #expect(windows.items.map(\.title) == ["Basic"])
        menu.performActionForItem(at: 0)
        windows.performActionForItem(at: 0)
        #expect(picked == ["New Tab", "Basic"])
    }
}
