import Foundation
import Testing
@testable import Moor

/// Moving tiles, dividers and folders around the dock.
@MainActor
struct ItemTests {
    let settings: SettingsFolder
    let a = app("A"), b = app("B"), c = app("C"), divider = DockItem(kind: .divider)

    init() throws { settings = try SettingsFolder() }

    // MARK: Dividers

    @Test(arguments: [(-1, "| A B C"), (0, "| A B C"), (1, "A | B C"), (2, "A B | C"), (3, "A B C |"), (9, "A B C |")])
    func dropsADraggedDivider(at index: Int, expected: String) {
        let store = settings.store([a, divider, b, c])
        store.move(divider, to: index)
        #expect(layout(store) == expected)
    }

    @Test func addsADividerOnEitherSide() {
        let store = settings.store([a, b])
        store.addDivider(.before, a)
        store.addDivider(.after, a)
        #expect(layout(store) == "| A | B")
    }

    @Test func addsNoDividerInsideAFolder() {
        let store = settings.store([folder("F", [a])])
        store.addDivider(.after, a)
        #expect(layout(store) == "[F: A]")
    }

    @Test func movesStopAtTheEnds() {
        let store = settings.store([a, divider, b])
        #expect(!store.canMove(a, by: -1))
        #expect(!store.canMove(b, by: 1))
        #expect(store.canMove(a, by: 1))
        store.move(a, by: -1)
        store.move(b, by: 1)
        #expect(layout(store) == "A | B")
        store.move(a, by: 1)
        #expect(layout(store) == "| A B")
    }

    @Test func ignoresAnItemThatIsGone() {
        let store = settings.store([a, b])
        store.move(c, to: 0)
        store.remove(c)
        #expect(layout(store) == "A B")
    }

    // MARK: Folders

    @Test func aNewFolderTakesTheItemsPlace() {
        let store = settings.store([a, b, c])
        store.addFolder(named: "F", holding: b)
        #expect(layout(store) == "A [F: B] C")
        store.addFolder(named: "Empty")
        #expect(layout(store) == "A [F: B] C [Empty: ]")
    }

    @Test func aNewFolderGoesAfterTheOneThatHeldTheItem() {
        let store = settings.store([folder("F", [a, b]), c])
        store.addFolder(named: "G", holding: a)
        #expect(layout(store) == "[F: B] [G: A] C")
    }

    @Test func putsItemsInAFolder() {
        let first = folder("F", [a]), second = folder("G", [])
        let store = settings.store([first, b, second])
        // From the dock, from another folder, and from outside the dock.
        store.put([b, a, c], in: second)
        #expect(layout(store) == "[F: ] [G: B A C]")
    }

    @Test func keepsDividersWidgetsAndFoldersOutOfFolders() {
        let target = folder("F", []), other = folder("G", [])
        let clock = DockItem(kind: .clock)
        let store = settings.store([target, divider, clock, other])
        store.put([divider, clock, other], in: target)
        #expect(layout(store) == "[F: ] | clock [G: ]")
    }

    @Test func losesNothingWhenTheFolderIsGone() {
        let store = settings.store([a])
        store.put([a], in: folder("Gone", []))
        #expect(layout(store) == "A")
    }

    @Test func takesItemsOutOfAFolder() {
        let group = folder("F", [a, b])
        let store = settings.store([group, c])
        store.moveOutOfFolder(a)
        #expect(layout(store) == "[F: B] A C")
        store.renameFolder(group, to: "Tools")
        #expect(layout(store) == "[Tools: B] A C")
        store.ungroup(group)
        #expect(layout(store) == "B A C")
    }

    @Test func movesAndRemovesInsideAFolder() {
        let store = settings.store([folder("F", [a, b]), c])
        // The end of the folder is the end, even with tiles after it.
        #expect(!store.canMove(b, by: 1))
        store.move(b, by: -1)
        #expect(layout(store) == "[F: B A] C")
        store.remove(a)
        #expect(layout(store) == "[F: B] C")
    }

    @Test func changesOnlyTheActiveSetup() {
        let store = settings.store([a])
        store.addSetup(named: "Other")
        store.add([b, divider])
        #expect(store.config.setups.map { layout($0.items) } == ["A", "B |"])
    }
}
