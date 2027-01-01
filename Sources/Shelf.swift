import AppKit
import SwiftUI

/// A file waiting on the shelf. This only points at the file, which stays where it is on disk.
struct ShelfFile: Codable, Equatable, Identifiable {
    var id = UUID()
    var path: String
    /// Finds the file again after it was moved or renamed.
    var bookmark: Data?

    init(_ url: URL) {
        path = url.standardizedFileURL.path
        bookmark = try? url.bookmarkData()
    }

    /// Lets the shelf draw and open a file the way the dock does.
    var item: DockItem { DockItem(id: id, kind: .file, target: path) }

    var exists: Bool { FileManager.default.fileExists(atPath: path) }

    /// The path comes first, because many apps save by putting a new file in the old one's place.
    mutating func follow() {
        guard !exists, let bookmark else { return }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                 bookmarkDataIsStale: &isStale),
              // A file in the Trash counts as gone.
              !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }),
              FileManager.default.fileExists(atPath: url.path) else { return }
        path = url.standardizedFileURL.path
        self.bookmark = (try? url.bookmarkData()) ?? bookmark
    }
}

/// Nothing here touches the files themselves.
extension DockStore {
    /// Every setup has the same shelf, so files stay on it when you switch.
    var shelf: [ShelfFile] { config.shelf ?? [] }

    /// Puts files on the shelf, each of them once. False if there are none, such as for a web link.
    @discardableResult
    func shelve(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL).map(ShelfFile.init)
        guard !files.isEmpty else { return false }
        update { config in
            var shelf = config.shelf ?? []
            for file in files where !shelf.contains(where: { $0.path == file.path }) { shelf.append(file) }
            config.shelf = shelf
        }
        return true
    }

    func takeOffShelf(_ ids: Set<UUID>) { update { $0.shelf?.removeAll { ids.contains($0.id) } } }

    func clearShelf() { update { $0.shelf = nil } }

    /// Finds files that were moved or renamed since. Ones that cannot be found stay, as their disk may come back.
    func followShelf() {
        update { config in
            for index in (config.shelf ?? []).indices { config.shelf?[index].follow() }
        }
    }

    /// Files on a hidden shelf are still there when it shows again.
    func toggleShelf() { update { $0.fileShelf = !$0.showsShelf } }
}

@MainActor
enum ShelfMenu {
    /// For the shelf itself.
    static func fill(_ menu: NSMenu, in store: DockStore) {
        menu.addButton("Clear Shelf", isEnabled: !store.shelf.isEmpty) { store.clearShelf() }
        menu.addLine()
        menu.addButton("Hide File Shelf") { store.toggleShelf() }
    }

    static func fill(_ menu: NSMenu, for file: ShelfFile, in store: DockStore) {
        menu.addButton("Open", isEnabled: file.exists) { store.open(file.item) }
        menu.addButton("Show in Finder", isEnabled: file.exists) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
        }
        menu.addLine()
        menu.addButton("Remove from Shelf") { store.takeOffShelf([file.id]) }
    }
}

/// The shelf on the dock. Files dropped on it wait there, and clicking it shows them.
struct ShelfTile: View {
    @ObservedObject var store: DockStore
    let size: CGFloat
    /// Gets the view that the open shelf points at.
    let action: (NSView) -> Void
    @ViewState private var anchor = NSView()
    @ViewState private var isDropTarget = false

    var body: some View {
        let count = store.shelf.count
        Button { action(anchor) } label: {
            VStack(spacing: IconTile.dotGap) {
                picture
                    .frame(width: size, height: size)
                    .background(TileAnchor(view: anchor))
                // Keeps the shelf level with the icons, which have a dot here.
                Color.clear.frame(width: IconTile.dotSize, height: IconTile.dotSize)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in store.shelve(urls) } isTargeted: { isDropTarget = $0 }
        .help(count == 0 ? "Shelf: drop files here to use them later" : "Shelf")
        .accessibilityLabel("File shelf")
        .accessibilityValue(count == 1 ? "1 file" : "\(count) files")
    }

    private var picture: some View {
        let side = size * 0.84
        let shape = RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
        return ZStack {
            if store.shelf.isEmpty {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: size * 0.36))
                    .foregroundStyle(.secondary)
                    .edged()
            } else {
                // The newest file is in front.
                let shown = Array(store.shelf.suffix(3))
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, file in
                    let place = CGFloat(index) - CGFloat(shown.count - 1) / 2
                    ItemIcon(item: file.item, size: size * 0.56)
                        .frame(width: size * 0.56, height: size * 0.56)
                        .offset(x: place * size * 0.12, y: place * size * 0.06)
                }
            }
        }
        .frame(width: side, height: side)
        .background(Color.primary.opacity(isDropTarget ? 0.25 : 0.12), in: shape)
        .overlay {
            shape.strokeBorder(isDropTarget ? Color.accentColor : Color.primary.opacity(0.3),
                               style: StrokeStyle(lineWidth: isDropTarget ? 2 : 1,
                                                  dash: store.shelf.isEmpty && !isDropTarget ? [3, 2] : []))
        }
    }
}

/// What the open shelf shows. Files are dragged out from here.
struct ShelfContents: View {
    @ObservedObject var store: DockStore
    let dragger: ShelfDragger
    var onOpen: () -> Void = {}

    private var size: CGFloat { store.config.iconSize }
    private static let mostRows = 5

    var body: some View {
        let files = store.shelf
        let present = files.filter(\.exists)
        VStack(spacing: 12) {
            Text("Shelf").font(.headline)
            if files.isEmpty {
                Text("Drop files here, then drag them\nout where you need them")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: size)
            }
            if present.count > 1 {
                Label("Drag all \(present.count)", systemImage: "square.stack.3d.up")
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.1), in: Capsule())
                    .overlay(ShelfDragArea(files: present, dragger: dragger, iconSize: size))
                    .accessibilityHidden(true)
            }
            grid(files)
        }
        .padding(16)
        .frame(minWidth: 140)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in store.shelve(urls) }
        .nativeMenu { ShelfMenu.fill($0, in: store) }
        .fixedSize()
    }

    @ViewBuilder
    private func grid(_ files: [ShelfFile]) -> some View {
        let columns = min(max(1, Int(Double(files.count).squareRoot().rounded(.up))), 6)
        let rows = stride(from: 0, to: files.count, by: columns).map { Array(files[$0..<min($0 + columns, files.count)]) }
        let stack = VStack(alignment: .leading, spacing: 10) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: 6) {
                    ForEach(row) { tile($0) }
                }
            }
        }
        if rows.count > Self.mostRows {
            // Ends halfway through a row, which shows that there is more.
            ScrollView { stack }.frame(height: (size + 28) * (CGFloat(Self.mostRows) - 0.5))
        } else {
            stack
        }
    }

    private func tile(_ file: ShelfFile) -> some View {
        let exists = file.exists
        let name = file.item.name
        let open = {
            onOpen()
            store.open(file.item)
        }
        return VStack(spacing: 2) {
            ItemIcon(item: file.item, size: size).frame(width: size, height: size)
            Text(name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: size + 24)
        }
        .opacity(exists ? 1 : 0.4)
        .overlay(ShelfDragArea(files: exists ? [file] : [], dragger: dragger, iconSize: size,
                               hint: exists ? name : "\(name) cannot be found", onClick: exists ? open : {}))
        .nativeMenu { ShelfMenu.fill($0, for: file, in: store) }
        .accessibilityElement()
        .accessibilityLabel(exists ? name : "\(name), cannot be found")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if exists { open() } }
    }
}

/// Follows a drag from the shelf to where it ends. SwiftUI's own drags tell neither where that is nor whether the
/// files were taken, and would let Finder move the originals.
@MainActor
final class ShelfDragger: NSObject, NSDraggingSource {
    private let store: DockStore
    /// Whether a point on the screen is on the shelf, open or on the dock.
    private let isOnShelf: (NSPoint) -> Bool
    private var dragged: Set<UUID> = []

    init(store: DockStore, isOnShelf: @escaping (NSPoint) -> Bool) {
        self.store = store
        self.isOnShelf = isOnShelf
    }

    func begin(_ files: [ShelfFile], from view: NSView, with event: NSEvent, iconSize: CGFloat) {
        guard !files.isEmpty else { return }
        let pointer = view.convert(event.locationInWindow, from: nil)
        let items = files.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: file.path))
            let shift = CGFloat(min(index, 4)) * 4
            item.setDraggingFrame(NSRect(x: pointer.x - iconSize / 2 + shift, y: pointer.y - iconSize / 2 - shift,
                                         width: iconSize, height: iconSize),
                                  contents: IconCache.icon(for: file.path))
            return item
        }
        start(files)
        view.beginDraggingSession(with: items, event: event, source: self)
    }

    func start(_ files: [ShelfFile]) { dragged = Set(files.map(\.id)) }

    /// Never a move or a delete, so the originals stay where they are whatever takes the files.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        Self.allowed
    }

    static let allowed: NSDragOperation = [.copy, .link]

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        end(at: point, operation: operation)
    }

    /// Files that were taken leave the shelf. Ones that nothing took, or that were put back, stay.
    func end(at point: NSPoint, operation: NSDragOperation) {
        defer { dragged = [] }
        guard !operation.isEmpty, !isOnShelf(point) else { return }
        store.takeOffShelf(dragged)
    }
}

/// Covers something on the open shelf to make it draggable.
private struct ShelfDragArea: NSViewRepresentable {
    let files: [ShelfFile]
    let dragger: ShelfDragger
    let iconSize: CGFloat
    var hint: String?
    var onClick: () -> Void = {}

    func makeNSView(context: Context) -> ShelfDragView { ShelfDragView() }

    func updateNSView(_ view: ShelfDragView, context: Context) {
        view.onClick = onClick
        view.toolTip = hint
        view.onDrag = { [files, dragger, iconSize] view, event in
            dragger.begin(files, from: view, with: event, iconSize: iconSize)
        }
    }
}

final class ShelfDragView: NSView {
    var onClick: () -> Void = {}
    var onDrag: (NSView, NSEvent) -> Void = { _, _ in }
    /// Where the button went down. Nil once that became a drag.
    private var pressed: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        // The hosting view opens the menu.
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        pressed = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let start = pressed.locationInWindow, now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) > 3 else { return }
        self.pressed = nil
        onDrag(self, pressed)
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed != nil else { return }
        pressed = nil
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}
