import IOKit.ps
import SwiftUI

/// Names SwiftUI's property wrapper type directly. In recent SDKs `@State` is a macro whose plugin
/// ships only with full Xcode, so this keeps the app buildable with the Command Line Tools.
typealias ViewState<Value> = SwiftUI.State<Value>

struct DockView: View {
    @ObservedObject var store: DockStore
    let folders: FolderPopover
    let previews: PreviewPopover
    @ObservedObject var magnifier: Magnifier
    /// Gets the point where the drag began, measured from the window's top left corner.
    var onDrag: (CGPoint) -> Void = { _ in }
    var onDragEnd: () -> Void = {}
    /// Called when the pointer comes onto the dock.
    var onPointer: () -> Void = {}
    /// Called with true while a divider is being dragged to a new place.
    var onDividerDrag: (Bool) -> Void = { _ in }
    @Environment(\.colorScheme) private var systemScheme
    @ViewState private var isDropTarget = false
    /// The divider being dragged and where it would land. It is saved when the drag ends.
    @ViewState private var movingDivider: (id: UUID, index: Int)?
    @ViewState private var tileFrames: [UUID: CGRect] = [:]

    /// Set when the dock would not fit on the display at the chosen icon size.
    var fittedSize: CGFloat?

    static let spacing: CGFloat = 8
    static let padding: CGFloat = 10
    private static let dividerLength: CGFloat = 14
    private static let menuButtonLength: CGFloat = 18

    private var shape: MagnifiedShape? { magnifier.shape }

    var size: CGFloat { fittedSize ?? store.config.iconSize }
    private var isVertical: Bool { store.config.isVertical }

    private var background: DockColor? { store.config.background }
    private var transparency: Double { store.config.transparency ?? 0 }
    /// Whether lines and text need to be stronger than on the frosted background.
    private var needsContrast: Bool { background != nil || transparency > 0 }
    /// Marks what is being pointed at or dropped on. The accent color could be lost on a chosen background.
    private var highlight: Color { background == nil ? .accentColor : .primary }

    private var shownItems: [DockItem] {
        guard let movingDivider else { return store.active.items }
        return store.active.items.moving(movingDivider.id, to: movingDivider.index)
    }

    /// How long each tile is along the dock when nothing is magnified, given how long the whole dock is then.
    func restingTiles(length: CGFloat) -> [MagnificationLayout.Tile] {
        typealias Tile = MagnificationLayout.Tile
        let icon = { (id: DockTile) in Tile(id: id, fixed: isVertical ? IconTile.dotGap + IconTile.dotSize : 0, growing: size) }
        var tiles: [Tile] = store.active.items.isEmpty ? [Tile(id: .placeholder)] : []
        var textTiles = Set(tiles.indices)
        for item in store.active.items {
            let id = DockTile.item(item.id)
            switch item.kind {
            case .file, .link, .folder: tiles.append(icon(id))
            case .divider: tiles.append(Tile(id: id, fixed: Self.dividerLength))
            // These keep their size, because text and rings that reach out of the dock would be hard to read.
            case .battery: tiles.append(Tile(id: id, fixed: size))
            case .clock:
                if !isVertical { textTiles.insert(tiles.count) }
                tiles.append(Tile(id: id, fixed: isVertical ? size : 0))
            }
        }
        if !store.unpinnedApps.isEmpty {
            tiles.append(Tile(id: .openAppsLine, fixed: Self.dividerLength - 1))
            tiles += store.unpinnedApps.map { icon(.app($0)) }
        }
        tiles.append(Tile(id: .menuButton, fixed: Self.menuButtonLength))

        // Only the text knows how long it is, so it gets what the other tiles leave.
        let known = tiles.reduce(0) { $0 + $1.length } + Self.spacing * CGFloat(tiles.count - 1) + Self.padding * 2
        for index in textTiles {
            tiles[index].fixed = max(length - known, 0) / CGFloat(textTiles.count)
        }
        return tiles
    }

    private func size(of tile: DockTile) -> CGFloat { size * (shape?.scales[tile] ?? 1) }

    /// Keeps a magnified tile as far from the near side of the dock as it is at rest.
    private func room<Tile: View>(for tile: DockTile, _ content: Tile) -> some View {
        let room = shape.map { $0.thickness + size(of: tile) - size }
        return content.frame(width: isVertical ? room : nil, height: isVertical ? nil : room)
    }

    /// The side the dock is nearest. Tiles and background stay lined up there while icons grow.
    private var nearSide: Alignment {
        guard let shape else { return .center }
        if isVertical { return shape.isNearStart ? .leading : .trailing }
        return shape.isNearStart ? .top : .bottom
    }

    private var windowAlignment: Alignment {
        guard let shape else { return .center }
        if isVertical { return shape.isNearStart ? .topLeading : .topTrailing }
        return shape.isNearStart ? .topLeading : .bottomLeading
    }

    var body: some View {
        let layout = isVertical
            ? AnyLayout(VStackLayout(alignment: nearSide.horizontal, spacing: Self.spacing))
            : AnyLayout(HStackLayout(alignment: nearSide.vertical, spacing: Self.spacing))
        let thickness = shape.map { $0.thickness + Self.padding * 2 }

        layout {
            if store.active.items.isEmpty {
                Text("Drop apps here")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: size, minHeight: size)
            }
            ForEach(shownItems) { item in
                room(for: .item(item.id), tile(item))
                    .background(GeometryReader { area in
                        Color.clear.preference(key: TileFrames.self, value: [item.id: area.frame(in: .named("dock"))])
                    })
                    .contextMenu { ItemMenu(store: store, item: item) }
            }
            if !store.unpinnedApps.isEmpty {
                room(for: .openAppsLine, openAppsLine)
                ForEach(store.unpinnedApps, id: \.self) { path in
                    let item = DockItem(kind: .file, target: path)
                    room(for: .app(path), IconTile(item: item, size: size(of: .app(path)), isRunning: true,
                                                previews: previews, popsOnHover: !store.config.magnifies) { store.open(item) })
                        .contextMenu {
                            Button("Keep in Dock") { store.add([item]) }
                            FolderPicker(store: store, item: item, title: "Keep in Folder")
                            QuitButtons(store: store, item: item)
                        }
                }
            }
            room(for: .menuButton, dockMenuButton)
        }
        .coordinateSpace(name: "dock")
        .onPreferenceChange(TileFrames.self) { if shape == nil { tileFrames = $0 } }
        .padding(Self.padding)
        .background(alignment: nearSide) {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            ZStack {
                DockBackground(shape: shape, color: background, transparency: transparency)
                shape.strokeBorder(isDropTarget ? highlight : Color.primary.opacity(0.15),
                                   lineWidth: isDropTarget ? 2 : 1)
            }
            // Magnified icons reach out of the dock rather than making it thicker.
            .frame(width: isVertical ? thickness : nil, height: isVertical ? nil : thickness)
        }
        // The usual second shade is too faint on a mid-tone color.
        .foregroundStyle(.primary, !needsContrast ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary.opacity(transparency > 0 ? 1 : 0.8)))
        // Text, dots and dividers go light or dark to suit the color, whatever mode the Mac is in.
        .environment(\.colorScheme, background.map { $0.isDark ? .dark : .light } ?? systemScheme)
        .environment(\.edgeStrength, min(transparency * 1.8, 0.9))
        .dropDestination(for: URL.self) { urls, _ in
            store.add(urls.map(DockItem.from))
            return !urls.isEmpty
        } isTargeted: { isDropTarget = $0 }
        // Works from anywhere on the dock except its dividers, which have a drag of their own. Icons are included. A drag that starts on an icon does not open it.
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { onDrag($0.startLocation) }
            .onEnded { _ in onDragEnd() })
        .contextMenu { dockMenu }
        .onContinuousHover { if case .active = $0 { onPointer() } }
        .fixedSize()
        .padding(isVertical ? .top : .leading, shape?.offset ?? 0)
        // While icons are magnified, the window is larger than the dock.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: windowAlignment)
    }

    /// A spot at the end of the dock that opens the dock's own menu when clicked.
    private var dockMenuButton: some View {
        Menu { dockMenu } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .edged()
                .rotationEffect(.degrees(isVertical ? 0 : 90))
                .frame(width: isVertical ? size : Self.menuButtonLength, height: isVertical ? Self.menuButtonLength : size)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Dock options")
        .accessibilityLabel("Dock options")
    }

    @ViewBuilder
    private var dockMenu: some View {
        SetupMenu(store: store)
        Divider()
        Button(isVertical ? "Make Horizontal" : "Make Vertical") {
            store.update { $0.vertical = !$0.isVertical }
        }
        Button("New Folder…") { FolderPrompt.create(in: store) }
        Button("Add Divider") { store.add([DockItem(kind: .divider)]) }
        Toggle("Magnify Icons", isOn: Binding(get: { store.config.magnifies },
                                              set: { isOn in store.update { $0.magnification = isOn } }))
        LookMenus(store: store)
        if PreviewAccess.isSupported {
            Toggle("Show Window Previews", isOn: Binding(get: { store.config.showsPreviews },
                                                         set: { _ in store.togglePreviews() }))
        }
        Divider()
        Button("Restart Moor") { AppControl.restart() }
        Button("Quit Moor") { NSApp.terminate(nil) }
        Divider()
        Button(Sponsor.title) { Sponsor.open() }
        // Not a button, so it shows greyed out.
        Text(Version.label)
    }

    /// Always there and thinner than the user's own dividers, which can be moved past anything but this.
    private var openAppsLine: some View {
        Color.primary.opacity(needsContrast ? 0.7 : 0.4)
            .frame(width: isVertical ? size * 0.6 : 1, height: isVertical ? 1 : size * 0.6)
            .edged()
            .padding(isVertical ? .vertical : .horizontal, 6)
            .contentShape(Rectangle())
            .help("Open apps")
    }

    /// Slides a divider between the other tiles while the dock stays where it is.
    private func dividerDrag(_ item: DockItem) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("dock"))
            .onChanged { drag in
                onDividerDrag(true)
                let pointer = isVertical ? drag.location.y : drag.location.x
                let index = store.active.items.filter { other in
                    guard other.id != item.id, let frame = tileFrames[other.id] else { return false }
                    return (isVertical ? frame.midY : frame.midX) < pointer
                }.count
                guard movingDivider?.id != item.id || movingDivider?.index != index else { return }
                withAnimation(.easeOut(duration: 0.15)) { movingDivider = (item.id, index) }
            }
            .onEnded { _ in
                if let movingDivider { store.move(item, to: movingDivider.index) }
                movingDivider = nil
                onDividerDrag(false)
            }
    }

    @ViewBuilder
    private func tile(_ item: DockItem) -> some View {
        let shownSize = size(of: .item(item.id))
        switch item.kind {
        case .file, .link:
            IconTile(item: item, size: shownSize, isRunning: store.isRunning(item), previews: previews,
                     popsOnHover: !store.config.magnifies) {
                store.open(item)
            }
        case .folder:
            FolderTile(store: store, folders: folders, folder: item, size: shownSize)
        case .divider:
            DividerLine(size: size, isVertical: isVertical, isMoving: movingDivider?.id == item.id,
                        isStrong: needsContrast,
                        highlight: highlight, color: item.color)
                .gesture(dividerDrag(item))
                .help("Drag to move this divider")
                .accessibilityElement()
                .accessibilityLabel("Divider")
        case .clock:
            ClockTile(size: size)
        case .battery:
            BatteryTile(size: size)
        }
    }
}

/// Where each pinned tile sits on the dock.
private struct TileFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The line between groups of tiles, across the direction the dock runs in.
struct DividerLine: View {
    let size: CGFloat
    let isVertical: Bool
    var isMoving = false
    /// For a background that can be close to the line's own shade.
    var isStrong = false
    var highlight = Color.accentColor
    /// Set when one was picked for this divider, which also makes it thicker.
    var color: DockColor?
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isHovering = false

    var body: some View {
        let thickness: CGFloat = color == nil ? 2 : 4
        Capsule()
            .fill(isMoving || isHovering ? highlight
                                         : color?.color ?? Color.primary.opacity(isStrong ? 0.85 : 0.65))
            // The dock is see-through, so a faint edge in the opposite shade keeps the line clear on any wallpaper.
            .background {
                // A picked color can match the background, so its edge is stronger and goes by the color itself.
                let isLight = color.map { !$0.isDark } ?? (colorScheme == .dark)
                Capsule().fill((isLight ? Color.black : Color.white).opacity(color == nil ? 0.35 : 0.6)).padding(-1)
            }
            .frame(width: isVertical ? size * 0.8 : thickness, height: isVertical ? thickness : size * 0.8)
            .edged()
            // Takes the same room whatever the thickness.
            .padding(isVertical ? .vertical : .horizontal, 7 - thickness / 2)
            // As wide as the icons and reaching into the gaps beside it, so a thin line is easy to grab.
            .frame(width: isVertical ? size : nil, height: isVertical ? nil : size)
            .contentShape(Rectangle().inset(by: -4))
            .onHover { isHovering = $0 }
    }
}

struct IconTile: View {
    /// The dot under an open app.
    static let dotSize: CGFloat = 4
    static let dotGap: CGFloat = 3

    let item: DockItem
    let size: CGFloat
    let isRunning: Bool
    let previews: PreviewPopover
    /// Off where the dock magnifies its icons.
    var popsOnHover = true
    let action: () -> Void
    @ViewState private var isHovering = false
    @ViewState private var anchor = NSView()

    var body: some View {
        Button(action: action) {
            VStack(spacing: Self.dotGap) {
                ItemIcon(item: item, size: size)
                    .frame(width: size, height: size)
                    .scaleEffect(isHovering && popsOnHover ? 1.12 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
                    .background(TileAnchor(view: anchor))
                Circle()
                    .fill(Color.primary.opacity(isRunning ? 0.7 : 0))
                    .frame(width: Self.dotSize, height: Self.dotSize)
                    .edged()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover {
            isHovering = $0
            if $0 { previews.pointerEntered(item, at: anchor) } else { previews.pointerLeft(anchor) }
        }
        .help(item.name)
        .accessibilityLabel(item.name)
    }
}

/// Magnifying draws the same icons many times a second, which is too often to ask macOS for them each time.
@MainActor
enum IconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let icon = icons[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }

    /// An app's icon can change when it is updated.
    static func clear() { icons = [:] }
}

/// The picture for an app, file or link.
struct ItemIcon: View {
    let item: DockItem
    let size: CGFloat

    var body: some View {
        if item.kind == .link {
            Image(systemName: "link")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size * 0.84, height: size * 0.84)
                .background(Color.accentColor.gradient,
                            in: RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        } else {
            Image(nsImage: IconCache.icon(for: item.target ?? ""))
                .resizable()
                .interpolation(.high)
        }
    }
}

private struct ClockTile: View {
    let size: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 1) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: size * 0.3, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(context.date, format: .dateTime.weekday(.abbreviated).day())
                    .font(.system(size: size * 0.2))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .edged()
            .fixedSize()
            .frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
        }
    }
}

private struct BatteryTile: View {
    let size: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let battery = Battery.read()
            ZStack {
                Circle().stroke(Color.primary.opacity(0.15), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: battery?.level ?? 0)
                    .stroke((battery?.level ?? 1) <= 0.2 ? Color.red : Color.green,
                            style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    if battery?.isCharging == true {
                        Image(systemName: "bolt.fill").font(.system(size: size * 0.16))
                    }
                    Text(battery.map { "\(Int(($0.level * 100).rounded()))" } ?? "AC")
                        .font(.system(size: size * 0.26, weight: .semibold, design: .rounded))
                }
            }
            .edged()
            .frame(width: size * 0.8, height: size * 0.8)
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .help("Battery")
        }
    }
}

private struct Battery {
    var level: Double
    var isCharging: Bool

    static func read() -> Battery? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?
                    .takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let max = details[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return Battery(level: Double(current) / Double(max),
                           isCharging: details[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }
}
