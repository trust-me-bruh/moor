import AppKit
import Combine

/// One thing in the dock.
struct DockItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case file, link, spacer, clock, battery }

    var id = UUID()
    var kind: Kind
    /// File path for `.file` (apps, folders and documents), URL string for `.link`.
    var target: String?

    var name: String {
        switch kind {
        case .file: return FileManager.default.displayName(atPath: target ?? "")
        case .link: return URL(string: target ?? "")?.host ?? target ?? "Link"
        case .spacer: return "Spacer"
        case .clock: return "Clock"
        case .battery: return "Battery"
        }
    }

    var isApp: Bool { kind == .file && (target ?? "").hasSuffix(".app") }

    static func from(_ url: URL) -> DockItem {
        url.isFileURL
            ? DockItem(kind: .file, target: url.path)
            : DockItem(kind: .link, target: url.absoluteString)
    }
}

/// A named set of items, such as Work or Personal.
struct Setup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var items: [DockItem]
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

    var isVertical: Bool { vertical ?? edge.isVertical }

    static var starter: DockConfig {
        func apps(_ ids: [String]) -> [DockItem] {
            ids.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .map(DockItem.from)
        }
        let widgets = [DockItem(kind: .spacer), DockItem(kind: .clock), DockItem(kind: .battery)]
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

    private let fileURL: URL
    private var observers: [NSObjectProtocol] = []

    init() {
        let folder = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Moor", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("config.json")

        if let data = try? Data(contentsOf: fileURL) {
            if let saved = try? JSONDecoder().decode(DockConfig.self, from: data), !saved.setups.isEmpty {
                config = saved
            } else {
                // Keep an unreadable file rather than overwriting it.
                let stamp = Int(Date().timeIntervalSince1970)
                let backup = folder.appendingPathComponent("config-unreadable-\(stamp).json")
                try? FileManager.default.moveItem(at: fileURL, to: backup)
                config = .starter
            }
        } else {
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

    func renameActive(to name: String) {
        update { $0.setups[$0.activeIndex].name = name }
    }

    func deleteActive() {
        guard config.setups.count > 1 else { return }
        update {
            $0.setups.remove(at: $0.activeIndex)
            $0.activeIndex = min($0.activeIndex, $0.setups.count - 1)
        }
    }

    func add(_ items: [DockItem]) {
        update { $0.setups[$0.activeIndex].items += items }
    }

    func remove(_ item: DockItem) {
        update { $0.setups[$0.activeIndex].items.removeAll { $0.id == item.id } }
    }

    func move(_ item: DockItem, by offset: Int) {
        update {
            var items = $0.setups[$0.activeIndex].items
            guard let from = items.firstIndex(where: { $0.id == item.id }),
                  items.indices.contains(from + offset) else { return }
            items.swapAt(from, from + offset)
            $0.setups[$0.activeIndex].items = items
        }
    }

    func isRunning(_ item: DockItem) -> Bool {
        item.isApp && runningApps.contains(Self.resolved(item.target ?? ""))
    }

    /// Open apps that the active setup does not already hold.
    var unpinnedApps: [String] {
        guard config.showRunningApps else { return [] }
        let pinned = Set(active.items.filter(\.isApp).map { Self.resolved($0.target ?? "") })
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
        isRunning(item) && Bundle(path: item.target ?? "")?.bundleIdentifier != "com.apple.finder"
    }

    /// A normal quit lets the app ask about unsaved changes. A forced one does not.
    func quit(_ item: DockItem, force: Bool = false) {
        guard canQuit(item) else { return }
        let path = Self.resolved(item.target ?? "")
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.bundleURL.map({ Self.resolved($0.path) }) == path {
            let sent = force ? app.forceTerminate() : app.terminate()
            if !sent { NSSound.beep() }
        }
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func refreshRunning() {
        var seen = Set<String>()
        runningApps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleURL.map { Self.resolved($0.path) } }
            .filter { seen.insert($0).inserted }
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
