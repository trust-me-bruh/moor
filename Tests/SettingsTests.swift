import Foundation
import Testing
@testable import Moor

/// Saved settings, including the ones that earlier versions wrote.
@MainActor
struct SettingsTests {
    /// What the very first version saved. It had no folders, called dividers spacers, and knew fewer settings.
    static let first = """
    {
      "activeIndex" : 1, "autoHide" : true, "edge" : "left", "iconSize" : 64, "showRunningApps" : false,
      "setups" : [
        { "id" : "11111111-1111-1111-1111-111111111111", "name" : "Work", "items" : [] },
        { "id" : "22222222-2222-2222-2222-222222222222", "name" : "Home", "items" : [
          { "id" : "33333333-3333-3333-3333-333333333333", "kind" : "file", "target" : "/Applications/A.app" },
          { "id" : "44444444-4444-4444-4444-444444444444", "kind" : "spacer" },
          { "id" : "55555555-5555-5555-5555-555555555555", "kind" : "link", "target" : "https://example.com/page" },
          { "id" : "66666666-6666-6666-6666-666666666666", "kind" : "clock" },
          { "id" : "77777777-7777-7777-7777-777777777777", "kind" : "battery" }
        ] }
      ]
    }
    """

    /// What the version that added folders saved, on a dock that had been dragged.
    static let withFolders = """
    {
      "activeIndex" : 0, "autoHide" : false, "edge" : "bottom", "iconSize" : 48, "showRunningApps" : true,
      "position" : { "display" : "37D8832A-2D66-02CA-B9F7-8F30A301B230", "x" : 0.25, "y" : 0.75 }, "vertical" : true,
      "setups" : [ { "id" : "11111111-1111-1111-1111-111111111111", "name" : "Work", "items" : [
        { "id" : "22222222-2222-2222-2222-222222222222", "kind" : "folder", "title" : "Tools", "items" : [
          { "id" : "33333333-3333-3333-3333-333333333333", "kind" : "file", "target" : "/Applications/A.app" } ] },
        { "id" : "44444444-4444-4444-4444-444444444444", "kind" : "spacer" }
      ] } ]
    }
    """

    @Test func readsSettingsFromTheFirstVersion() throws {
        let folder = try SettingsFolder(Self.first)
        let store = folder.store()

        #expect(store.config.setups.map(\.name) == ["Work", "Home"])
        #expect(store.active.name == "Home")
        #expect(layout(store) == "A | link clock battery")
        #expect(store.config.edge == .left)
        #expect(store.config.isVertical)
        #expect(store.config.autoHide)
        #expect(store.config.iconSize == 64)
        #expect(!store.config.showRunningApps)
        // Settings that did not exist yet get their defaults.
        #expect(store.config.magnifies)
        #expect(!store.config.showsPreviews)
        #expect(store.config.showsBadges)
        #expect(store.config.showsNowPlaying)
        #expect(store.config.background == nil)
        #expect(store.config.transparency == nil)
        #expect(try folder.names() == ["config.json"])
    }

    @Test func readsSettingsFromTheVersionThatAddedFolders() throws {
        let folder = try SettingsFolder(Self.withFolders)
        let store = folder.store()

        #expect(layout(store) == "[Tools: A] |")
        #expect(store.config.isVertical)
        #expect(store.config.position?.x == 0.25)
        #expect(store.config.position?.y == 0.75)
        #expect(try folder.names() == ["config.json"])
    }

    @Test func savesEveryChangeAndReadsItBack() throws {
        let settings = try SettingsFolder()
        let store = settings.store([app("A"), DockItem(kind: .divider), folder("Tools", [app("B")])])
        store.setColor(DockColor.dividerPresets[0].color, of: store.active.items[1])
        store.setBackground(DockColor.presets[7].color)
        store.update {
            $0.vertical = true
            $0.position = DockPosition(display: "display", x: 0.1, y: 0.9)
            $0.transparency = 0.5
            $0.magnification = false
            $0.windowPreviews = true
            $0.badges = false
            $0.nowPlaying = false
        }

        let reopened = settings.store()
        #expect(reopened.config == store.config)
        #expect(reopened.active.items[1].color == DockColor.dividerPresets[0].color)
    }

    /// Renaming this in the file would make every dock with a divider unreadable.
    @Test func dividersKeepTheirFirstNameInTheFile() throws {
        let folder = try SettingsFolder()
        _ = folder.store([DockItem(kind: .divider)])
        #expect(try String(contentsOf: folder.file, encoding: .utf8).contains("\"spacer\""))
    }

    @Test(arguments: ["not json", "{}", #"{"setups":[],"activeIndex":0,"edge":"bottom","autoHide":false,"iconSize":48,"showRunningApps":true}"#])
    func keepsACopyOfSettingsItCannotRead(_ text: String) throws {
        let folder = try SettingsFolder(text)
        let store = folder.store()

        #expect(store.config.setups.map(\.name) == ["Work", "Personal"])
        let copy = try #require(try folder.names().first { $0.hasPrefix("config-unreadable-") })
        #expect(try String(contentsOf: folder.url.appendingPathComponent(copy), encoding: .utf8) == text)
    }

    /// Such as after copying them from another Mac with the wrong permissions.
    @Test func keepsSettingsItCannotOpen() throws {
        let folder = try SettingsFolder(Self.first)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.file.path)
        folder.store().update { $0.autoHide = true }

        let copy = try #require(try folder.names().first { $0.hasPrefix("config-unreadable-") })
        let path = folder.url.appendingPathComponent(copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        #expect(try String(contentsOf: path, encoding: .utf8) == Self.first)
    }

    @Test func aNewDockLeavesNoCopy() throws {
        let folder = try SettingsFolder()
        folder.store().update { $0.autoHide = true }
        #expect(try folder.names() == ["config.json"])
    }

    @Test(arguments: [(-3, 0), (99, 1)])
    func startsOnASetupThatExists(saved: Int, expected: Int) throws {
        let text = Self.first.replacingOccurrences(of: "\"activeIndex\" : 1", with: "\"activeIndex\" : \(saved)")
        #expect(try SettingsFolder(text).store().config.activeIndex == expected)
    }

    @Test func switchesAndDeletesSetups() throws {
        let folder = try SettingsFolder(Self.first)
        let store = folder.store()
        store.activate(5)
        #expect(store.active.name == "Home")
        store.delete(store.active)
        #expect(store.active.name == "Work")
        // The last setup stays.
        store.delete(store.active)
        #expect(store.config.setups.map(\.name) == ["Work"])
        store.addSetup(named: "New")
        #expect(store.active.name == "New")
    }

    @Test(arguments: [(0, "Work"), (1, "Home")])
    func deletingAnotherSetupKeepsTheActiveOne(active: Int, name: String) throws {
        let store = try SettingsFolder(Self.first).store()
        store.addSetup(named: "New")
        store.activate(active)
        store.delete(store.config.setups[active == 0 ? 1 : 0])
        #expect(store.active.name == name)
        #expect(store.config.setups.map(\.name) == [name, "New"])
    }

    @Test func renamesAndDeletesNothingThatIsGone() throws {
        let store = try SettingsFolder(Self.first).store()
        let gone = Setup(name: "Gone", items: [])
        store.rename(gone, to: "Back")
        store.delete(gone)
        #expect(store.config.setups.map(\.name) == ["Work", "Home"])
    }
}
