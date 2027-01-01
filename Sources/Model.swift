import AppKit
import Combine

/// One thing in the dock.
struct DockItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case file, link, folder, clock, battery
        /// Saved under its first name, so settings from earlier versions still load.
        case divider = "spacer"
    }

    var id = UUID()
    var kind: Kind
    /// File path for `.file` (apps, folders and documents), URL string for `.link`.
    var target: String?
    /// The name and contents of a `.folder`, which groups tiles in the dock and is not a folder on disk.
    var title: String?
    var items: [DockItem]?
    /// Only for a `.divider`. Nil suits the background.
    var color: DockColor?

    var name: String {
        switch kind {
        case .file: return FileManager.default.displayName(atPath: target ?? "")
        case .link: return URL(string: target ?? "")?.host ?? target ?? "Link"
        case .folder: return title ?? "Folder"
        case .divider: return "Divider"
        case .clock: return "Clock"
        case .battery: return "Battery"
        }
    }

    var isApp: Bool { kind == .file && (target ?? "").hasSuffix(".app") }
    /// The clock, which also has the date, and the battery next to it.
    var isWidget: Bool { kind == .clock || kind == .battery }
    /// Widgets, dividers and other folders stay on the dock itself.
    var canGoInFolder: Bool { kind == .file || kind == .link }

    static func from(_ url: URL) -> DockItem {
        url.isFileURL
            ? DockItem(kind: .file, target: url.path)
            : DockItem(kind: .link, target: url.absoluteString)
    }
}

extension Array where Element == DockItem {
    /// The index counts the other items only.
    func moving(_ id: UUID, to index: Int) -> [DockItem] {
        guard let item = first(where: { $0.id == id }) else { return self }
        var others = filter { $0.id != id }
        others.insert(item, at: Swift.min(Swift.max(index, 0), others.count))
        return others
    }
}

enum DividerSide { case before, after }

/// A named set of items, such as Work or Personal.
struct Setup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var items: [DockItem]

    var folders: [DockItem] { items.filter { $0.kind == .folder } }
    /// Every tile, with folders replaced by what they hold.
    var flattened: [DockItem] { items.flatMap { $0.kind == .folder ? $0.items ?? [] : [$0] } }

    func folder(holding id: UUID) -> DockItem? {
        folders.first { ($0.items ?? []).contains { $0.id == id } }
    }

    /// Changes the list that holds an item, which is the dock itself or one of its folders.
    mutating func editList(holding id: UUID, _ change: (inout [DockItem], Int) -> Void) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            change(&items, index)
            return
        }
        for folder in items.indices {
            guard var contents = items[folder].items,
                  let index = contents.firstIndex(where: { $0.id == id }) else { continue }
            change(&contents, index)
            items[folder].items = contents
            return
        }
    }
}

enum DockEdge: String, Codable, CaseIterable {
    case left, bottom, right
    var isVertical: Bool { self != .bottom }
}

/// A spot the dock was dragged to.
struct DockPosition: Codable, Equatable {
    /// The display's UUID, which stays the same across restarts.
    var display: String?
    /// The dock's centre as a fraction of the display's usable area, so it survives a resolution change.
    var x: Double
    var y: Double
}

struct DockConfig: Codable, Equatable {
    var setups: [Setup]
    var activeIndex = 0
    /// Where the dock sits when `position` is nil.
    var edge: DockEdge = .bottom
    /// Set once the dock has been dragged away from its edge.
    var position: DockPosition?
    /// Set once a direction has been picked. Otherwise the edge decides, as in Apple's Dock.
    var vertical: Bool?
    var autoHide = false
    var iconSize: Double = 48
    var showRunningApps = true
    /// Off until chosen, because it needs a permission. Optional so settings from earlier versions still load.
    var windowPreviews: Bool?
    /// Today's events on hover. Off until chosen, because it needs a permission too.
    var agenda: Bool?
    /// On unless turned off.
    var badges: Bool?
    /// On unless turned off.
    var magnification: Bool?
    /// Frosted when nil.
    var background: DockColor?
    /// How much of the background is taken away, from 0 to 1. Optional so settings from earlier versions still load.
    var transparency: Double?

    static let sizes: [(name: String, iconSize: Double)] = [("Small", 36), ("Medium", 48), ("Large", 64)]
    /// Never fully clear, because the dock still needs an edge and something to drag it by.
    static let transparencies: [(name: String, value: Double)] = [
        ("None", 0), ("25%", 0.25), ("50%", 0.5), ("75%", 0.75),
    ]

    var magnifies: Bool { magnification ?? true }
    var showsPreviews: Bool { windowPreviews ?? false }
    var showsAgenda: Bool { agenda ?? false }
    var showsBadges: Bool { badges ?? true }

    var isVertical: Bool { vertical ?? edge.isVertical }

    static var starter: DockConfig {
        func apps(_ ids: [String]) -> [DockItem] {
            ids.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .map(DockItem.from)
        }
        let widgets = [DockItem(kind: .divider), DockItem(kind: .clock), DockItem(kind: .battery)]
        return DockConfig(setups: [
            Setup(name: "Work",
                  items: apps(["com.apple.finder", "com.apple.Safari", "com.apple.mail",
                               "com.apple.iCal", "com.apple.Notes", "com.apple.Terminal"]) + widgets),
            Setup(name: "Personal",
                  items: apps(["com.apple.finder", "com.apple.MobileSMS", "com.apple.Photos",
                               "com.apple.Music", "com.apple.Maps"]) + widgets),
        ])
    }
}

/// Holds the dock's settings and writes every change to disk.
@MainActor
final class DockStore: ObservableObject {
    @Published private(set) var config: DockConfig
    /// Paths of the open apps that have a Dock icon, in launch order.
    @Published private(set) var runningApps: [String] = []
    /// The path of the app that quit last, until it is open again. Only menus use it, so changing it draws nothing.
    private(set) var lastQuit: String?
    /// What open apps show on their icons, such as an unread count, by path.
    @Published private(set) var badges: [String: String] = [:]
    /// Nil on a Mac without one.
    @Published private(set) var battery: Battery?

    private let fileURL: URL
    private var observers: [NSObjectProtocol] = []

    nonisolated static var defaultFolder: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Moor", isDirectory: true)
    }

    /// Tests pass a folder of their own, so they never touch the real settings.
    init(folder: URL = DockStore.defaultFolder) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("config.json")

        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(DockConfig.self, from: data), !saved.setups.isEmpty {
            config = saved
        } else {
            // Keep an unreadable file rather than overwriting it. The first time, there is none to move.
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = folder.appendingPathComponent("config-unreadable-\(stamp).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            config = .starter
        }
        config.activeIndex = min(max(config.activeIndex, 0), config.setups.count - 1)

        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshRunning() }
            })
        }
    }

    var active: Setup { config.setups[config.activeIndex] }

    func update(_ change: (inout DockConfig) -> Void) {
        var next = config
        change(&next)
        guard next != config else { return }
        config = next
        save()
    }

    func setColor(_ color: DockColor?, of divider: DockItem) {
        updateActive { $0.editList(holding: divider.id) { list, index in list[index].color = color } }
    }

    func setBackground(_ color: DockColor?) { update { $0.background = color } }

    var hasCustomBackground: Bool {
        config.background.map { !DockColor.presets.map(\.color).contains($0) } ?? false
    }

    func activate(_ index: Int) {
        guard config.setups.indices.contains(index) else { return }
        update { $0.activeIndex = index }
    }

    func addSetup(named name: String) {
        update {
            $0.setups.append(Setup(name: name, items: []))
            $0.activeIndex = $0.setups.count - 1
        }
    }

    func rename(_ setup: Setup, to name: String) {
        guard let index = config.setups.firstIndex(where: { $0.id == setup.id }) else { return }
        update { $0.setups[index].name = name }
    }

    func delete(_ setup: Setup) {
        guard config.setups.count > 1, let index = config.setups.firstIndex(where: { $0.id == setup.id }) else { return }
        update {
            $0.setups.remove(at: index)
            // The same setup stays active, unless it is the one that went.
            if index < $0.activeIndex { $0.activeIndex -= 1 }
            $0.activeIndex = min($0.activeIndex, $0.setups.count - 1)
        }
    }

    func add(_ items: [DockItem]) {
        update { $0.setups[$0.activeIndex].items += items }
    }

    /// Puts a divider on the dock right before or after an item that is on the dock itself.
    func addDivider(_ side: DividerSide, _ item: DockItem) {
        updateActive { setup in
            guard let index = setup.items.firstIndex(where: { $0.id == item.id }) else { return }
            setup.items.insert(DockItem(kind: .divider), at: side == .before ? index : index + 1)
        }
    }

    func remove(_ item: DockItem) {
        updateActive { $0.editList(holding: item.id) { list, index in list.remove(at: index) } }
    }

    func move(_ item: DockItem, by offset: Int) {
        updateActive {
            $0.editList(holding: item.id) { list, index in
                guard list.indices.contains(index + offset) else { return }
                list.swapAt(index, index + offset)
            }
        }
    }

    /// Whether an item has a neighbour that many places along to swap with.
    func canMove(_ item: DockItem, by offset: Int) -> Bool {
        let list = active.folder(holding: item.id)?.items ?? active.items
        guard let index = list.firstIndex(where: { $0.id == item.id }) else { return false }
        return list.indices.contains(index + offset)
    }

    /// Puts an item that is on the dock itself at a place counted without the item.
    func move(_ item: DockItem, to index: Int) {
        updateActive { $0.items = $0.items.moving(item.id, to: index) }
    }

    private func updateActive(_ change: (inout Setup) -> Void) {
        update { change(&$0.setups[$0.activeIndex]) }
    }

    // MARK: Folders

    /// The new folder takes the item's place, or goes after the folder that held it.
    func addFolder(named name: String, holding item: DockItem? = nil) {
        updateActive { setup in
            var index = setup.items.count
            if let item {
                if let place = setup.items.firstIndex(where: { $0.id == item.id }) {
                    index = place
                } else if let old = setup.folder(holding: item.id),
                          let place = setup.items.firstIndex(where: { $0.id == old.id }) {
                    index = place + 1
                }
                setup.editList(holding: item.id) { list, index in list.remove(at: index) }
            }
            setup.items.insert(DockItem(kind: .folder, title: name, items: item.map { [$0] } ?? []), at: index)
        }
    }

    /// Moves items into a folder. Ones that are not in the dock yet are added.
    func put(_ items: [DockItem], in folder: DockItem) {
        updateActive { setup in
            guard setup.items.contains(where: { $0.id == folder.id }) else { return }
            for item in items where item.canGoInFolder {
                setup.editList(holding: item.id) { list, index in list.remove(at: index) }
            }
            setup.editList(holding: folder.id) { list, index in
                list[index].items = (list[index].items ?? []) + items.filter(\.canGoInFolder)
            }
        }
    }

    /// Puts an item back on the dock, right after the folder it was in.
    func moveOutOfFolder(_ item: DockItem) {
        updateActive { setup in
            guard let folder = setup.folder(holding: item.id) else { return }
            setup.editList(holding: item.id) { list, index in list.remove(at: index) }
            setup.editList(holding: folder.id) { list, index in list.insert(item, at: index + 1) }
        }
    }

    func renameFolder(_ folder: DockItem, to name: String) {
        updateActive { $0.editList(holding: folder.id) { list, index in list[index].title = name } }
    }

    /// Replaces a folder with what it holds.
    func ungroup(_ folder: DockItem) {
        updateActive {
            $0.editList(holding: folder.id) { list, index in
                list.replaceSubrange(index...index, with: list[index].items ?? [])
            }
        }
    }

    // MARK: Apps

    /// A folder counts as running when any app in it is.
    func isRunning(_ item: DockItem) -> Bool {
        if item.kind == .folder { return (item.items ?? []).contains(where: isRunning) }
        return item.isApp && runningApps.contains(Self.resolved(item.target ?? ""))
    }

    /// A folder shows the counts of its apps together.
    func badge(of item: DockItem) -> String? {
        guard config.showsBadges else { return nil }
        if item.kind == .folder {
            // An app can be in a folder twice, but its count is still the same one.
            let paths = Set((item.items ?? []).filter(\.isApp).map { Self.resolved($0.target ?? "") })
            return Badge.combined(paths.sorted().compactMap { badges[$0] })
        }
        return item.isApp ? badges[Self.resolved(item.target ?? "")] : nil
    }

    func refreshBadges(reading read: (pid_t) -> String? = BadgeReader.label) {
        var found: [String: String] = [:]
        if config.showsBadges {
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                guard let url = app.bundleURL, let label = read(app.processIdentifier) else { continue }
                found[Self.resolved(url.path)] = label
            }
        }
        // Publishing draws the dock again, so only do it for a change.
        if found != badges { badges = found }
    }

    func setBadges(_ badges: [String: String]) { self.badges = badges }

    /// macOS also reports changes that do not show, such as the time left.
    func setBattery(_ battery: Battery?) {
        if battery != self.battery { self.battery = battery }
    }

    func toggleBadges() {
        update { $0.badges = !$0.showsBadges }
        refreshBadges()
    }

    /// Open apps that the active setup does not already hold.
    var unpinnedApps: [String] {
        guard config.showRunningApps else { return [] }
        let pinned = Set(active.flattened.filter(\.isApp).map { Self.resolved($0.target ?? "") })
        return runningApps.filter { !pinned.contains($0) }
    }

    func open(_ item: DockItem) {
        guard let target = item.target else { return }
        let url = item.kind == .file ? URL(fileURLWithPath: target) : URL(string: target)
        guard let url else { return }
        if item.isApp {
            let options = NSWorkspace.OpenConfiguration()
            options.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: options) { _, error in
                if error != nil { DispatchQueue.main.async { NSSound.beep() } }
            }
        } else if !NSWorkspace.shared.open(url) {
            NSSound.beep()
        }
    }

    /// Finder is left out, as in Apple's Dock, because it is meant to stay open.
    func canQuit(_ item: DockItem) -> Bool {
        item.isApp && isRunning(item) && Bundle(path: item.target ?? "")?.bundleIdentifier != "com.apple.finder"
    }

    /// A normal quit lets the app ask about unsaved changes. A forced one does not.
    func quit(_ item: DockItem, force: Bool = false) {
        guard canQuit(item) else { return }
        for app in running(item) {
            let sent = force ? app.forceTerminate() : app.terminate()
            if !sent { NSSound.beep() }
        }
    }

    /// The app that quit last, however it was quit. Nil once it is open again or no longer on this Mac.
    var reopenable: DockItem? {
        lastQuit.flatMap { FileManager.default.fileExists(atPath: $0) ? DockItem(kind: .file, target: $0) : nil }
    }

    func processes(of item: DockItem) -> Set<pid_t> { Set(running(item).map(\.processIdentifier)) }

    private func running(_ item: DockItem) -> [NSRunningApplication] {
        let path = Self.resolved(item.target ?? "")
        return NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && app.bundleURL.map { Self.resolved($0.path) } == path
        }
    }

    /// Turning previews on is also when macOS asks for the permission they need.
    func togglePreviews() {
        update { $0.windowPreviews = !$0.showsPreviews }
        if config.showsPreviews && !PreviewAccess.canSeeWindows { PreviewAccess.requestScreenRecording() }
    }

    /// Asks for its permission in the same way.
    func toggleAgenda() {
        update { $0.agenda = !$0.showsAgenda }
        if config.showsAgenda && !CalendarAccess.canRead { CalendarAccess.request() }
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func refreshRunning() {
        let all = NSWorkspace.shared.runningApplications
        func paths(_ apps: [NSRunningApplication]) -> [String] {
            var seen = Set<String>()
            return apps.compactMap { $0.bundleURL.map { Self.resolved($0.path) } }.filter { seen.insert($0).inserted }
        }
        setRunning(paths(all.filter { $0.activationPolicy == .regular }), all: Set(paths(all)))
    }

    /// `all` also holds apps without a Dock icon, because an app that only hides its icon has not quit.
    func setRunning(_ running: [String], all: Set<String>) {
        if let quit = runningApps.last(where: { !all.contains($0) }) { lastQuit = quit }
        if let path = lastQuit, all.contains(path) { lastQuit = nil }
        // macOS also reports background helpers, which are not on the dock and should not disturb it.
        if running != runningApps { runningApps = running }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(config).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Moor could not save its settings: \(error.localizedDescription)")
        }
    }
}
