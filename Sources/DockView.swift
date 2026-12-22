import IOKit.ps
import SwiftUI

/// Names SwiftUI's property wrapper type directly. In recent SDKs `@State` is a macro whose plugin
/// ships only with full Xcode, so this keeps the app buildable with the Command Line Tools.
typealias ViewState<Value> = SwiftUI.State<Value>

struct DockView: View {
    @ObservedObject var store: DockStore
    let folders: FolderPopover
    /// Gets the point where the drag began, measured from the window's top left corner.
    var onDrag: (CGPoint) -> Void = { _ in }
    var onDragEnd: () -> Void = {}
    @ViewState private var isDropTarget = false

    /// Set when the dock would not fit on the display at the chosen icon size.
    var fittedSize: CGFloat?

    private var size: CGFloat { fittedSize ?? store.config.iconSize }
    private var isVertical: Bool { store.config.isVertical }

    var body: some View {
        let layout = isVertical
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))

        layout {
            if store.active.items.isEmpty {
                Text("Drop apps here")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: size, minHeight: size)
            }
            ForEach(store.active.items) { item in
                tile(item).contextMenu { ItemMenu(store: store, item: item) }
            }
            if !store.unpinnedApps.isEmpty {
                // A divider of the user's own at the end already marks where the open apps start.
                if store.active.items.last?.kind != .divider { divider }
                ForEach(store.unpinnedApps, id: \.self) { path in
                    let item = DockItem(kind: .file, target: path)
                    IconTile(item: item, size: size, isRunning: true) { store.open(item) }
                        .contextMenu {
                            Button("Keep in Dock") { store.add([item]) }
                            FolderPicker(store: store, item: item, title: "Keep in Folder")
                            QuitButtons(store: store, item: item)
                        }
                }
            }
            dockMenuButton
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isDropTarget ? Color.accentColor : Color.primary.opacity(0.15),
                              lineWidth: isDropTarget ? 2 : 1)
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.add(urls.map(DockItem.from))
            return !urls.isEmpty
        } isTargeted: { isDropTarget = $0 }
        // Works from anywhere on the dock, icons included. A drag that starts on an icon does not open it.
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { onDrag($0.startLocation) }
            .onEnded { _ in onDragEnd() })
        .contextMenu { dockMenu }
        .fixedSize()
    }

    /// A spot at the end of the dock that opens the dock's own menu when clicked.
    private var dockMenuButton: some View {
        Menu { dockMenu } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isVertical ? 0 : 90))
                .frame(width: isVertical ? size : 18, height: isVertical ? 18 : size)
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
        Button(isVertical ? "Make Horizontal" : "Make Vertical") {
            store.update { $0.vertical = !$0.isVertical }
        }
        Button("New Folder…") { FolderPrompt.create(in: store) }
        Button("Add Divider") { store.add([DockItem(kind: .divider)]) }
        Divider()
        Button("Restart Moor") { AppControl.restart() }
        Button("Quit Moor") { NSApp.terminate(nil) }
    }

    private var divider: some View {
        DividerLine(size: size, isVertical: isVertical)
    }

    @ViewBuilder
    private func tile(_ item: DockItem) -> some View {
        switch item.kind {
        case .file, .link:
            IconTile(item: item, size: size, isRunning: store.isRunning(item)) { store.open(item) }
        case .folder:
            FolderTile(store: store, folders: folders, folder: item, size: size)
        case .divider:
            divider
                .help("Divider")
                .accessibilityElement()
                .accessibilityLabel("Divider")
        case .clock:
            ClockTile(size: size)
        case .battery:
            BatteryTile(size: size)
        }
    }
}

/// The line between groups of tiles, across the direction the dock runs in.
struct DividerLine: View {
    let size: CGFloat
    let isVertical: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(0.65))
            // The dock is see-through, so a faint edge in the opposite shade keeps the line clear on any wallpaper.
            .background {
                Capsule().fill((colorScheme == .dark ? Color.black : Color.white).opacity(0.35)).padding(-1)
            }
            .frame(width: isVertical ? size * 0.8 : 2, height: isVertical ? 2 : size * 0.8)
            .padding(isVertical ? .vertical : .horizontal, 6)
            // As wide as the icons, so a thin line is still easy to right-click.
            .frame(width: isVertical ? size : nil, height: isVertical ? nil : size)
            .contentShape(Rectangle())
    }
}

struct IconTile: View {
    let item: DockItem
    let size: CGFloat
    let isRunning: Bool
    let action: () -> Void
    @ViewState private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ItemIcon(item: item, size: size)
                    .frame(width: size, height: size)
                    .scaleEffect(isHovering ? 1.12 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
                Circle()
                    .fill(Color.primary.opacity(isRunning ? 0.7 : 0))
                    .frame(width: 4, height: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(item.name)
        .accessibilityLabel(item.name)
    }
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
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.target ?? ""))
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
