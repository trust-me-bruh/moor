import Foundation
import Testing
@testable import Moor

/// A folder for one test's settings, deleted when the test ends. Tests must never open a DockStore without one,
/// because that would be the real dock's.
final class SettingsFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("MoorTests-\(UUID().uuidString)")
    var file: URL { url.appendingPathComponent("config.json") }

    init(_ json: String? = nil) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let json { try Data(json.utf8).write(to: file) }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }

    @MainActor func store() -> DockStore { DockStore(folder: url) }

    /// A store whose only setup holds these items. Open apps are left out, because they differ between Macs.
    @MainActor func store(_ items: [DockItem]) -> DockStore {
        let store = store()
        store.update {
            $0 = DockConfig(setups: [Setup(name: "Test", items: items)])
            $0.showRunningApps = false
        }
        return store
    }
}

func app(_ name: String) -> DockItem { DockItem(kind: .file, target: "/Applications/\(name).app") }

func folder(_ name: String, _ items: [DockItem]) -> DockItem { DockItem(kind: .folder, title: name, items: items) }

/// Spells out what is on the dock, such as "A | [Work: B C]", so a failed test is easy to read.
@MainActor func layout(_ store: DockStore) -> String { layout(store.active.items) }

func layout(_ items: [DockItem]) -> String {
    items.map { item in
        switch item.kind {
        case .divider: return "|"
        case .folder: return "[\(item.title ?? ""): \(layout(item.items ?? []))]"
        case .file: return URL(fileURLWithPath: item.target ?? "").deletingPathExtension().lastPathComponent
        default: return item.kind.rawValue
        }
    }.joined(separator: " ")
}

func isClose(_ a: CGFloat, _ b: CGFloat, within distance: CGFloat = 0.01) -> Bool { abs(a - b) <= distance }
