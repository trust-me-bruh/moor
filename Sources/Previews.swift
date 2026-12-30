import AppKit
import Combine
import ScreenCaptureKit
import SwiftUI

/// What macOS has to allow before Moor can show and pick out other apps' windows.
@MainActor
enum PreviewAccess {
    /// Pictures of single windows need macOS 14.
    static var isSupported: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    /// Screen Recording, for window pictures and titles.
    static var canSeeWindows: Bool { CGPreflightScreenCaptureAccess() }
    /// Accessibility, for bringing one window forward rather than the whole app.
    static var canPickWindows: Bool { AXIsProcessTrusted() }

    /// macOS shows its own question only the first time, so later requests open System Settings instead.
    static func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { openSettings("Privacy_ScreenCapture") }
    }

    static func requestAccessibility() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    static func openSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// One open window of another app.
struct AppWindow: Identifiable, Equatable {
    let id: CGWindowID
    let title: String
    /// In global coordinates measured from the top left, as Accessibility uses too.
    let frame: CGRect
    let isOnScreen: Bool
}

extension AppWindow {
    init(_ window: SCWindow) {
        self.init(id: window.windowID, title: window.title ?? "", frame: window.frame, isOnScreen: window.isOnScreen)
    }
}

/// Which Spaces a window is in. macOS has no public way to ask, so this looks the function up by name.
/// If it ever goes away, windows in other Spaces are left out of previews and nothing else changes.
enum WindowSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let functions: (Connection, CopySpaces)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(library, "CGSMainConnectionID"),
              let copySpaces = dlsym(library, "CGSCopySpacesForWindows") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copySpaces, to: CopySpaces.self))
    }()

    static func holding(_ window: CGWindowID) -> [Int] {
        guard let (connection, copySpaces) = functions else { return [] }
        let everySpace: Int32 = 7
        return copySpaces(connection(), everySpace, [window] as CFArray)?.takeRetainedValue() as? [Int] ?? []
    }
}

/// The windows of the app being previewed. Pictures are kept in memory only, and only while shown.
@MainActor
final class PreviewModel: ObservableObject {
    static let limit = 12
    nonisolated static let pictureSize = CGSize(width: 180, height: 112)

    let item: DockItem
    /// Off when only the song is shown.
    let showsWindows: Bool
    /// Set for an app that plays music.
    let nowPlaying: NowPlayingModel?
    @Published private(set) var windows: [AppWindow] = []
    @Published private(set) var hiddenCount = 0
    @Published private(set) var pictures: [CGWindowID: CGImage] = [:]

    init(item: DockItem, showsWindows: Bool = true, nowPlaying: NowPlayingModel? = nil) {
        self.item = item
        self.showsWindows = showsWindows
        self.nowPlaying = nowPlaying
    }

    /// Without Screen Recording, a note about that takes the place of the windows.
    var hasContents: Bool {
        nowPlaying?.hasCard == true || (showsWindows && (!PreviewAccess.canSeeWindows || !windows.isEmpty))
    }

    /// Asks the player and looks at the windows at the same time, so neither has to wait for the other.
    func refreshAll(processes: Set<pid_t>, scale: CGFloat) async {
        async let song: Void? = nowPlaying?.refresh()
        if showsWindows, PreviewAccess.canSeeWindows, #available(macOS 14, *) {
            await refresh(processes: processes, scale: scale)
        }
        await song
    }

    /// Lists the windows again and takes new pictures of them.
    @available(macOS 14, *)
    func refresh(processes: Set<pid_t>, scale: CGFloat) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
              !Task.isCancelled else { return }
        let candidates = content.windows.filter { window in
            guard let owner = window.owningApplication, processes.contains(owner.processID) else { return false }
            return window.windowLayer == 0 && window.frame.width >= 80 && window.frame.height >= 60
        }
        let elsewhere = await Self.openOffScreen(candidates.filter { !$0.isOnScreen }, all: content.windows,
                                                 processes: processes)
        guard !Task.isCancelled else { return }
        // Windows come back in no useful order. Their ids follow the order they were opened in, so tiles stay put.
        let found = candidates
            .filter { $0.isOnScreen || elsewhere.contains($0.windowID) }
            .sorted { $0.windowID < $1.windowID }
        let shown = found.count > Self.limit
            ? Array((found.filter(\.isOnScreen) + found.filter { !$0.isOnScreen }).prefix(Self.limit))
            : found
        let next = shown.map(AppWindow.init)
        if windows != next { windows = next }
        if hiddenCount != found.count - shown.count { hiddenCount = found.count - shown.count }
        pictures = pictures.filter { id, _ in next.contains { $0.id == id } }

        await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
            for window in shown {
                group.addTask { (window.windowID, await Self.picture(of: window, scale: scale)) }
            }
            for await (id, image) in group {
                // Keep the last picture of a window that cannot be captured now, such as a minimized one.
                if let image, !Task.isCancelled { pictures[id] = image }
            }
        }
    }

    /// Apps keep closed windows and helper windows around off screen, and macOS lists those too. A window counts as
    /// open if it is in a Space that is not showing now, or if the app itself still lists it, as for a minimized one.
    @available(macOS 14, *)
    private nonisolated static func openOffScreen(_ windows: [SCWindow], all: [SCWindow],
                                                  processes: Set<pid_t>) async -> Set<CGWindowID> {
        let titled = windows.filter { $0.title?.isEmpty == false }
        guard !titled.isEmpty else { return [] }
        let showing = Set(all.filter { $0.isOnScreen && $0.windowLayer == 0 }.compactMap { window -> Int? in
            let spaces = WindowSpaces.holding(window.windowID)
            // One in several Spaces does not tell which of them is showing.
            return spaces.count == 1 ? spaces[0] : nil
        })
        let listed = AXIsProcessTrusted() ? processes.flatMap(WindowRaiser.windows) : []
        return Set(titled.filter { window in
            let spaces = WindowSpaces.holding(window.windowID)
            if !showing.isEmpty && !spaces.isEmpty && showing.isDisjoint(with: spaces) { return true }
            return WindowRaiser.match(AppWindow(window), in: listed) != nil
        }.map(\.windowID))
    }

    @available(macOS 14, *)
    private nonisolated static func picture(of window: SCWindow, scale: CGFloat) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let settings = SCStreamConfiguration()
        let fit = min(pictureSize.width / window.frame.width, pictureSize.height / window.frame.height, 1) * scale
        settings.width = max(1, Int(window.frame.width * fit))
        settings.height = max(1, Int(window.frame.height * fit))
        settings.showsCursor = false
        settings.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
    }
}

/// What a preview shows: the song of an app that plays music, and a picture for each window, or what is needed before
/// there can be any.
struct PreviewContents: View {
    @ObservedObject var model: PreviewModel
    let isVertical: Bool
    var onPick: (AppWindow) -> Void = { _ in }
    var onAllowRecording: () -> Void = {}
    var onAllowAccessibility: () -> Void = {}
    var onAllowPlayer: () -> Void = {}
    var onTurnOffPlayer: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let nowPlaying = model.nowPlaying {
                NowPlayingCard(model: nowPlaying, onAllow: onAllowPlayer, onTurnOff: onTurnOffPlayer)
            }
            if !model.showsWindows {
                EmptyView()
            } else if PreviewAccess.canSeeWindows {
                if !model.windows.isEmpty { windowGrid }
            } else {
                permissionNote("Allow Moor under Screen Recording to see your windows here, then restart Moor. "
                               + "If it is already on, remove it from the list and add it again.",
                               button: "Allow…", action: onAllowRecording)
                    .font(.callout)
            }
        }
        .padding(12)
        .fixedSize()
    }

    private var windowGrid: some View {
        let count = model.windows.count
        let columns = isVertical ? (count + 3) / 4 : min(count, 4)
        let rows = stride(from: 0, to: count, by: max(columns, 1)).map {
            Array(model.windows[$0..<min($0 + columns, count)])
        }
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(row) { window in
                        WindowTile(item: model.item, window: window, picture: model.pictures[window.id]) {
                            onPick(window)
                        }
                    }
                }
            }
            if model.hiddenCount > 0 {
                Text("And \(model.hiddenCount) more").font(.caption).foregroundStyle(.secondary)
            }
            if count > 1 && !PreviewAccess.canPickWindows {
                permissionNote("Allow Accessibility so a click opens the window you pick.",
                               button: "Allow…", action: onAllowAccessibility)
                    .font(.caption)
            }
        }
    }

    private func permissionNote(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: action).controlSize(.small)
        }
        .frame(width: 240, alignment: .leading)
    }
}

private struct WindowTile: View {
    let item: DockItem
    let window: AppWindow
    let picture: CGImage?
    let action: () -> Void
    @ViewState private var isHovering = false

    private var title: String { window.title.isEmpty ? item.name : window.title }

    var body: some View {
        let size = PreviewModel.pictureSize
        Button(action: action) {
            VStack(spacing: 5) {
                Group {
                    if let picture {
                        Image(decorative: picture, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else {
                        ItemIcon(item: item, size: 48).frame(width: 48, height: 48)
                    }
                }
                .frame(width: size.width, height: size.height)
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: size.width)
            }
            .padding(6)
            .background(Color.primary.opacity(isHovering ? 0.14 : 0),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
    }
}

/// Shows the windows of one open app at a time, next to the tile the pointer rests on.
@MainActor
final class PreviewPopover {
    private let store: DockStore
    private let popover = NSPopover()
    private var model: PreviewModel?
    private(set) weak var anchor: NSView?
    /// The tile the pointer is on, whether or not its preview has opened yet.
    private weak var hovered: NSView?
    private var openTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var pointerTimer: Timer?
    private var lastInside = Date()
    private var clickMonitors: [Any] = []
    private var subscriptions: Set<AnyCancellable> = []
    /// Set by the dock.
    weak var folders: FolderPopover?

    /// Tests use players of their own.
    private let connect: @MainActor (MusicPlayer, pid_t) -> PlayerConnection

    init(store: DockStore, connect: @escaping @MainActor (MusicPlayer, pid_t) -> PlayerConnection = PlayerConnection.live) {
        self.store = store
        self.connect = connect
        popover.behavior = .applicationDefined
        popover.animates = false
        // The tile may be gone or somewhere else after any change to the dock.
        store.$config.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.close() }.store(in: &subscriptions)
        store.$runningApps.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.close() }.store(in: &subscriptions)
    }

    var isOpen: Bool { model != nil }

    // MARK: Opening

    /// An open folder takes the space that previews of tiles outside it need.
    private func isBlocked(_ tile: NSView) -> Bool {
        guard let folders, folders.isOpen else { return false }
        return !folders.holds(tile)
    }

    private var showsWindows: Bool { PreviewAccess.isSupported && store.config.showsPreviews }

    private func player(of item: DockItem) -> MusicPlayer? {
        store.config.showsNowPlaying ? MusicPlayer(item) : nil
    }

    func pointerEntered(_ item: DockItem, at tile: NSView) {
        hovered = tile
        openTask?.cancel()
        guard showsWindows || player(of: item) != nil, store.isRunning(item), !isBlocked(tile) else { return }
        if isOpen && anchor === tile { return }
        // Long enough that crossing the dock, or other tiles on the way to an open preview, opens nothing.
        let delay: Duration = isOpen ? .milliseconds(250) : .milliseconds(450)
        openTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.hovered === tile,
                  NSEvent.pressedMouseButtons == 0, !self.isBlocked(tile) else { return }
            await self.open(item, at: tile)
        }
    }

    func pointerLeft(_ tile: NSView) {
        guard hovered === tile else { return }
        hovered = nil
        openTask?.cancel()
    }

    private func open(_ item: DockItem, at tile: NSView) async {
        let processes = store.processes(of: item)
        let process = processes.first
        let nowPlaying = player(of: item).flatMap { player in
            process.map { NowPlayingModel(player: player, connection: connect(player, $0)) }
        }
        let next = PreviewModel(item: item, showsWindows: showsWindows, nowPlaying: nowPlaying)
        let scale = tile.window?.backingScaleFactor ?? 2
        // With the pictures in hand, the preview opens at its final size instead of growing.
        await next.refreshAll(processes: processes, scale: scale)
        guard !Task.isCancelled else { return }
        guard next.hasContents else { return hide() }
        guard let window = tile.window, window.isVisible, hovered === tile else { return }
        hide()

        let contents = PreviewContents(model: next, isVertical: store.config.isVertical, onPick: { [weak self] in
            self?.pick($0)
        }, onAllowRecording: { [weak self] in
            self?.close()
            PreviewAccess.requestScreenRecording()
        }, onAllowAccessibility: { [weak self] in
            self?.close()
            PreviewAccess.requestAccessibility()
        }, onAllowPlayer: { [weak self] in
            self?.close()
            if let process { Task { await PlayerConnection.requestPermission(process: process) } }
        }, onTurnOffPlayer: { [weak self] in
            self?.close()
            self?.store.update { $0.nowPlaying = false }
        })
        let host = MenuHostingView(rootView: contents)
        let controller = NSViewController()
        controller.view = host
        popover.contentViewController = controller
        popover.contentSize = host.fittingSize
        model = next
        anchor = tile
        show(from: tile, in: window)
        watchPointer()
        watchClicks()
        if nowPlaying != nil || (next.showsWindows && PreviewAccess.canSeeWindows) {
            keepFresh(next, host: host, scale: scale)
        }
    }

    /// Points at the tile on the dock. In an open folder it opens beyond the folder, so it covers no other tiles.
    private func show(from tile: NSView, in window: NSWindow) {
        let isVertical = store.config.isVertical
        guard let folders, folders.holds(tile), let dock = folders.dockWindow, let content = window.contentView else {
            return popover.show(relativeTo: tile.bounds, of: tile,
                                preferredEdge: PopoverEdge.awayFromDock(window, isVertical: isVertical))
        }
        let spot = tile.convert(tile.bounds, to: content)
        let rect = isVertical
            ? NSRect(x: content.bounds.minX, y: spot.minY, width: content.bounds.width, height: spot.height)
            : NSRect(x: spot.minX, y: content.bounds.minY, width: spot.width, height: content.bounds.height)
        popover.show(relativeTo: rect, of: content,
                     preferredEdge: PopoverEdge.awayFromDock(dock, isVertical: isVertical))
    }

    /// Looks again every second, so the preview follows the song and what the windows show.
    private func keepFresh(_ shown: PreviewModel, host: NSView, scale: CGFloat) {
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.model === shown else { return }
                await shown.refreshAll(processes: self.store.processes(of: shown.item), scale: scale)
                guard !Task.isCancelled, self.model === shown else { return }
                guard shown.hasContents else { return self.hide() }
                // SwiftUI applies the change on the next pass, so measure after it.
                await Task.yield()
                host.layoutSubtreeIfNeeded()
                if self.popover.contentSize != host.fittingSize { self.popover.contentSize = host.fittingSize }
            }
        }
    }

    // MARK: Closing

    func close() {
        openTask?.cancel()
        hide()
    }

    /// Leaves a preview that is about to open alone. Moving to the next tile closes one while the other gets ready.
    private func hide() {
        guard isOpen else { return }
        model = nil
        anchor = nil
        refreshTask?.cancel()
        pointerTimer?.invalidate()
        pointerTimer = nil
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        popover.close()
        // Lets go of the pictures.
        popover.contentViewController = nil
    }

    /// Closes a preview that belongs to a window about to go away.
    func close(in window: NSWindow) {
        if anchor?.window === window { close() }
    }

    /// Hover events stop at the tile's edge, so follow the pointer across the gap to the preview.
    private func watchPointer() {
        lastInside = Date()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func checkPointer() {
        guard let anchor, let window = anchor.window, window.isVisible, window.alphaValue > 0 else { return hide() }
        let tile = window.convertToScreen(anchor.convert(anchor.bounds, to: nil)).insetBy(dx: -6, dy: -6)
        let preview = popover.contentViewController?.view.window?.frame ?? .zero
        let mouse = NSEvent.mouseLocation
        if tile.contains(mouse) || preview.insetBy(dx: -6, dy: -6).contains(mouse) {
            lastInside = Date()
        } else if Date().timeIntervalSince(lastInside) > 0.35 {
            hide()
        }
    }

    /// Any click outside the preview closes it, including one that opens a tile or its menu.
    private func watchClicks() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { clickMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window !== self.popover.contentViewController?.view.window else { return }
                self.close()
            }
            return event
        }) { clickMonitors.append(monitor) }
    }

    // MARK: Picking a window

    private func pick(_ window: AppWindow) {
        guard let item = model?.item else { return }
        let processes = store.processes(of: item)
        close()
        // Without Accessibility, or for a window in another Space, bring the app forward instead.
        if !(PreviewAccess.canPickWindows && WindowRaiser.raise(window, of: processes)) { store.open(item) }
    }
}

/// Brings one window of another app forward. Needs Accessibility.
enum WindowRaiser {
    static func raise(_ target: AppWindow, of processes: Set<pid_t>) -> Bool {
        for process in processes {
            let windows = windows(of: process)
            guard let index = match(target, in: windows) else { continue }
            let window = windows[index].element
            if value(kAXMinimizedAttribute, of: window) as? Bool == true {
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            guard AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success else { return false }
            return AXUIElementSetAttributeValue(application(process), kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
        }
        return false
    }

    /// The windows an app says it has open, including minimized ones but not ones in other Spaces.
    static func windows(of process: pid_t) -> [(element: AXUIElement, title: String, frame: CGRect?)] {
        let found = value(kAXWindowsAttribute, of: application(process)) as? [AXUIElement] ?? []
        return found.map { ($0, value(kAXTitleAttribute, of: $0) as? String ?? "", frame(of: $0)) }
    }

    private static func application(_ process: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(process)
        // An app that has stopped responding must not freeze the dock.
        AXUIElementSetMessagingTimeout(app, 1)
        return app
    }

    static func match(_ target: AppWindow, in windows: [(element: AXUIElement, title: String, frame: CGRect?)]) -> Int? {
        match(target, ids: windows.map { id(of: $0.element) }, titles: windows.map(\.title), frames: windows.map(\.frame))
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    /// Not public either, so it is looked up by name like the Spaces.
    private static let getWindow: GetWindow? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        return dlsym(everywhere, "_AXUIElementGetWindow").map { unsafeBitCast($0, to: GetWindow.self) }
    }()

    private static func id(of window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let getWindow, getWindow(window, &id) == .success, id != 0 else { return nil }
        return id
    }

    /// By id if macOS shares it. Apps such as Chrome give Accessibility other titles, and full-size windows are all in
    /// the same place, so title and place are only for when it does not. Either one will do if only one window fits.
    static func match(_ target: AppWindow, ids: [CGWindowID?], titles: [String], frames: [CGRect?]) -> Int? {
        if let index = ids.firstIndex(of: target.id) { return index }
        if !ids.isEmpty && !ids.contains(nil) { return nil }
        let samePlace = frames.indices.filter { index in
            guard let frame = frames[index] else { return false }
            return abs(frame.minX - target.frame.minX) < 2 && abs(frame.minY - target.frame.minY) < 2
                && abs(frame.width - target.frame.width) < 2 && abs(frame.height - target.frame.height) < 2
        }
        let sameTitle = titles.indices.filter { !target.title.isEmpty && titles[$0] == target.title }
        if let both = samePlace.first(where: sameTitle.contains) { return both }
        if samePlace.count == 1 { return samePlace[0] }
        return sameTitle.count == 1 ? sameTitle[0] : nil
    }

    static func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = value(kAXPositionAttribute, of: window), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(kAXSizeAttribute, of: window), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin)
        AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
        return frame
    }
}
