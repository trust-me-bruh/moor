import AppKit
import Combine
import SwiftUI

/// A folder on the dock, drawn as small copies of what it holds. Clicking it opens or closes it.
struct FolderTile: View {
    @ObservedObject var store: DockStore
    let folder: DockItem
    let size: CGFloat
    /// Gets the view that the open folder points at.
    let action: (NSView) -> Void
    @ViewState private var anchor = NSView()
    @ViewState private var isDropTarget = false

    var body: some View {
        Button { action(anchor) } label: {
            VStack(spacing: IconTile.dotGap) {
                preview
                    .frame(width: size, height: size)
                    .badge(store.badge(of: folder), size: size)
                    .background(TileAnchor(view: anchor))
                Circle()
                    .fill(Color.primary.opacity(store.isRunning(folder) ? 0.7 : 0))
                    .frame(width: IconTile.dotSize, height: IconTile.dotSize)
                    .edged()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            store.put(urls.map(DockItem.from), in: folder)
            return !urls.isEmpty
        } isTargeted: { isDropTarget = $0 }
        .help(folder.name)
        .accessibilityLabel("\(folder.name), folder")
        .accessibilityValue(store.badge(of: folder) ?? "")
    }

    private var preview: some View {
        let items = folder.items ?? []
        let columns = items.count > 4 ? 3 : 2
        let side = size * 0.84
        let gap = side * 0.06
        let icon = (side * 0.84 - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let shape = RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
        return VStack(alignment: .leading, spacing: gap) {
            ForEach(rows(of: Array(items.prefix(columns * columns)), columns: columns), id: \.first?.id) { row in
                HStack(spacing: gap) {
                    ForEach(row) { ItemIcon(item: $0, size: icon).frame(width: icon, height: icon) }
                }
            }
        }
        .frame(width: side * 0.84, height: side * 0.84, alignment: .topLeading)
        .frame(width: side, height: side)
        .background(Color.primary.opacity(0.12), in: shape)
        .overlay {
            shape.strokeBorder(isDropTarget ? Color.accentColor : Color.primary.opacity(0.12),
                               lineWidth: isDropTarget ? 2 : 1)
        }
    }
}

private func rows(of items: [DockItem], columns: Int) -> [[DockItem]] {
    stride(from: 0, to: items.count, by: columns).map {
        Array(items[$0..<min($0 + columns, items.count)])
    }
}

/// Puts a plain view behind a tile, so a popover knows where to point.
struct TileAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// What an open folder shows.
struct FolderContents: View {
    @ObservedObject var store: DockStore
    let folderID: UUID
    let previews: PreviewPopover
    var onOpen: () -> Void = {}

    private var folder: DockItem? { store.active.folders.first { $0.id == folderID } }
    private var size: CGFloat { store.config.iconSize }

    var body: some View {
        let items = folder?.items ?? []
        let columns = max(1, Int(Double(items.count).squareRoot().rounded(.up)))
        VStack(spacing: 12) {
            Text(folder?.name ?? "")
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: 240)
            if items.isEmpty {
                Text("Drop apps here")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: size)
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows(of: items, columns: columns), id: \.first?.id) { row in
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(row) { tile($0) }
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 140)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let folder else { return false }
            store.put(urls.map(DockItem.from), in: folder)
            return !urls.isEmpty
        }
        .fixedSize()
    }

    private func tile(_ item: DockItem) -> some View {
        VStack(spacing: 2) {
            IconTile(item: item, size: size, isRunning: store.isRunning(item), badge: store.badge(of: item),
                     previews: previews) {
                onOpen()
                store.open(item)
            }
            Text(item.name)
                .font(.caption)
                .lineLimit(1)
                .frame(width: size + 24)
        }
        .nativeMenu { ItemMenu.fill($0, for: item, in: store) }
    }
}

@MainActor
enum PopoverEdge {
    /// Toward the middle of the display, so a dock at any edge has room for it.
    static func awayFromDock(_ window: NSWindow, isVertical: Bool) -> NSRectEdge {
        let area = window.screen?.visibleFrame ?? .zero
        if isVertical { return window.frame.midX < area.midX ? .maxX : .minX }
        return window.frame.midY < area.midY ? .maxY : .minY
    }
}

/// Shows one open folder at a time, or the file shelf, next to its tile.
@MainActor
final class FolderPopover {
    private let store: DockStore
    private let previews: PreviewPopover
    private let popover = NSPopover()
    private enum Content: Equatable {
        case folder(UUID)
        case shelf
    }

    private var content: Content?
    /// Lives as long as the dock, because a drag can outlast the open shelf it began in.
    private(set) lazy var dragger = ShelfDragger(store: store) { [weak self] in self?.isOnShelf($0) ?? false }
    private weak var anchor: NSView?
    /// Whether there were files on the shelf when it was last drawn.
    private var hadFiles = false
    private var monitors: [Any] = []
    private var subscription: AnyCancellable?
    private var closing: AnyCancellable?

    init(store: DockStore, previews: PreviewPopover) {
        self.store = store
        self.previews = previews
        // A transient popover does not notice clicks in other apps while Moor is inactive, so watch for them here.
        popover.behavior = .applicationDefined
        // @Published sends before the value changes, so look on the next pass.
        subscription = store.$config.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }
        // Lets go of what the folder showed, but only once it has faded out, and not if another one has opened since.
        closing = NotificationCenter.default.publisher(for: NSPopover.didCloseNotification, object: popover)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isOpen else { return }
                self.popover.contentViewController = nil
            }
    }

    var isOpen: Bool { content != nil }

    /// The dock's window, while a folder is open.
    var dockWindow: NSWindow? { anchor?.window }

    /// Whether a view is inside the folder that is open.
    func holds(_ view: NSView) -> Bool {
        guard let window = popover.contentViewController?.view.window else { return false }
        return view.window === window
    }

    func toggle(_ folder: DockItem, from anchor: NSView) {
        toggle(.folder(folder.id), from: anchor) {
            MenuHostingView(rootView: FolderContents(
                store: store, folderID: folder.id, previews: previews, onOpen: { [weak self] in self?.close() }))
        }
    }

    func toggleShelf(from anchor: NSView) {
        toggle(.shelf, from: anchor) {
            store.followShelf()
            return MenuHostingView(rootView: ShelfContents(
                store: store, dragger: dragger, onOpen: { [weak self] in self?.close() }))
        }
    }

    /// While the shelf is open, whether a point on the screen is on it or on its tile.
    private func isOnShelf(_ point: NSPoint) -> Bool {
        guard content == .shelf else { return false }
        if popover.contentViewController?.view.window?.frame.contains(point) == true { return true }
        guard let anchor, let window = anchor.window else { return false }
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(point)
    }

    private func toggle(_ next: Content, from anchor: NSView, _ makeHost: () -> NSView) {
        let wasOpen = content == next
        close()
        previews.close()
        guard !wasOpen, let window = anchor.window else { return }

        let host = makeHost()
        hadFiles = !store.shelf.isEmpty
        let controller = NSViewController()
        controller.view = host
        popover.contentViewController = controller
        popover.contentSize = host.fittingSize
        content = next
        self.anchor = anchor
        popover.show(relativeTo: anchor.bounds, of: anchor,
                     preferredEdge: PopoverEdge.awayFromDock(window, isVertical: store.config.isVertical))
        watchClicks()
    }

    func close() {
        guard isOpen else { return }
        if let window = popover.contentViewController?.view.window { previews.close(in: window) }
        content = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        popover.close()
    }

    private func refresh() {
        switch content {
        case nil: return
        case .folder(let id): guard store.active.folders.contains(where: { $0.id == id }) else { return close() }
        // Taking the last file off closes it too, unless it was opened empty.
        case .shelf: guard store.config.showsShelf, !(hadFiles && store.shelf.isEmpty) else { return close() }
        }
        hadFiles = !store.shelf.isEmpty
        if let host = popover.contentViewController?.view { popover.contentSize = host.fittingSize }
    }

    /// Closes the folder on a click anywhere else. Its own tile is left out, because that click closes it too.
    private func watchClicks() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.closeUnlessInside(event) }
            return event
        }) { monitors.append(monitor) }
    }

    private func closeUnlessInside(_ event: NSEvent) {
        if let window = event.window, window === popover.contentViewController?.view.window { return }
        if let anchor, event.window === anchor.window,
           anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) { return }
        close()
    }
}
