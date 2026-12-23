import AppKit
import ColorSync
import Combine
import SwiftUI

/// Lets a click act on a tile straight away, although the dock never becomes the active window.
private final class DockHostingView: NSHostingView<DockView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The floating window that holds the dock, including where it sits and when it hides.
@MainActor
final class DockPanelController {
    private let store: DockStore
    private let folders: FolderPopover
    private let previews: PreviewPopover
    private let panel: NSPanel
    private let host: DockHostingView
    private var subscription: AnyCancellable?
    private var screenObserver: NSObjectProtocol?
    private var hideTimer: Timer?
    private var isHidden = false
    private var lastInside = Date()
    /// From the window's origin to the pointer, while the dock is being dragged.
    private var dragOffset: CGSize?
    private var dragStart: CGPoint?
    private var isMovingDivider = false

    /// Where the dock is when it shows and nothing is magnified.
    private var restFrame = NSRect.zero
    private let magnifier = Magnifier()
    private var magnifyTimer: Timer?
    private var lastStep = Date()
    /// From 0, at rest, to 1.
    private var magnifyProgress: CGFloat = 0
    /// Where the pointer last was on the dock, measured along it from its start at rest. Nil once it has left.
    private var magnifyPoint: CGFloat?
    /// The same, but kept while the icons shrink after the pointer has left.
    private var lastPoint: CGFloat = 0
    private var magnifiedAreas: [NSRect] = []

    private let margin: CGFloat = 8

    init(store: DockStore) {
        self.store = store
        previews = PreviewPopover(store: store)
        folders = FolderPopover(store: store, previews: previews)
        previews.folders = folders
        host = DockHostingView(rootView: DockView(store: store, folders: folders, previews: previews,
                                                  magnifier: magnifier))
        host.sizingOptions = [.intrinsicContentSize]
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host

        host.rootView.onDrag = { [weak self] start in self?.drag(from: start) }
        host.rootView.onDragEnd = { [weak self] in self?.endDrag() }
        host.rootView.onPointer = { [weak self] in self?.startMagnifying() }
        host.rootView.onDividerDrag = { [weak self] moving in
            if moving { self?.previews.close() }
            self?.isMovingDivider = moving
        }

        // @Published sends before the value changes, so lay out on the next pass.
        subscription = store.$config.combineLatest(store.$runningApps)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.configChanged() }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.layout(animated: false) }
        }
        layout(animated: false)
        panel.orderFrontRegardless()
    }

    private func configChanged() {
        if store.config.autoHide {
            startWatchingMouse()
        } else {
            hideTimer?.invalidate()
            hideTimer = nil
            isHidden = false
        }
        layout(animated: true)
    }

    private func layout(animated: Bool) {
        guard !isDragging, let screen = dockScreen else { return }
        IconCache.clear()
        // Sizes are measured at rest. If icons are magnified now, they are again before anything is drawn.
        let wasMagnified = magnifier.shape != nil
        magnifier.shape = nil
        let size = fittedSize(on: screen)
        restFrame = shownFrame(size: size, on: screen)
        if wasMagnified {
            if store.config.magnifies && !isHidden { return magnify(on: screen) }
            stopMagnifying()
            panel.hasShadow = true
        }
        let frame = isHidden ? hiddenFrame(size: size, on: screen) : restFrame
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = isHidden ? 0 : 1
            }
        } else {
            panel.setFrame(frame, display: true)
            panel.alphaValue = isHidden ? 0 : 1
        }
        panel.invalidateShadow()
    }

    /// Shrinks the icons when the dock would be longer than the display, as Apple's Dock does.
    private func fittedSize(on screen: NSScreen) -> CGSize {
        let vertical = store.config.isVertical
        let area = screen.visibleFrame
        let room = (vertical ? area.height : area.width) - margin * 2
        func measure(_ iconSize: CGFloat?) -> CGSize {
            host.rootView.fittedSize = iconSize
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        func length(_ size: CGSize) -> CGFloat { vertical ? size.height : size.width }

        var size = measure(nil)
        guard length(size) > room else { return size }
        // Padding and gaps keep their size, so use two measurements to find how much the icons add.
        let full = store.config.iconSize
        let half = length(measure(full / 2))
        let perPoint = (length(size) - half) / (full / 2)
        var iconSize = perPoint > 0 ? (full / 2 + (room - half) / perPoint).rounded(.down) : full / 2
        iconSize = max(iconSize, 16)
        size = measure(iconSize)
        while length(size) > room, iconSize > 16 {
            iconSize -= 1
            size = measure(iconSize)
        }
        return size
    }

    /// `visibleFrame` leaves out Apple's Dock and the menu bar, so the two docks do not overlap.
    private func shownFrame(size: CGSize, on screen: NSScreen) -> NSRect {
        let area = screen.visibleFrame
        if let position = store.config.position {
            let x = area.minX + area.width * position.x - size.width / 2
            let y = area.minY + area.height * position.y - size.height / 2
            return NSRect(x: max(area.minX, min(x, area.maxX - size.width)),
                          y: max(area.minY, min(y, area.maxY - size.height)),
                          width: size.width, height: size.height)
        }
        let origin: NSPoint
        switch store.config.edge {
        case .bottom: origin = NSPoint(x: area.midX - size.width / 2, y: area.minY + margin)
        case .left: origin = NSPoint(x: area.minX + margin, y: area.midY - size.height / 2)
        case .right: origin = NSPoint(x: area.maxX - size.width - margin, y: area.midY - size.height / 2)
        }
        return NSRect(origin: origin, size: size)
    }

    /// Slides a little toward the edge and fades, so it never crosses onto a neighbouring screen.
    /// Away from an edge it only fades.
    private func hiddenFrame(size: CGSize, on screen: NSScreen) -> NSRect {
        let frame = shownFrame(size: size, on: screen)
        guard store.config.position == nil else { return frame }
        switch store.config.edge {
        case .bottom: return frame.offsetBy(dx: 0, dy: -margin)
        case .left: return frame.offsetBy(dx: -margin, dy: 0)
        case .right: return frame.offsetBy(dx: margin, dy: 0)
        }
    }

    /// The display the dock was dragged to, or the one with the menu bar if that is not connected.
    private var dockScreen: NSScreen? {
        if let display = store.config.position?.display,
           let screen = NSScreen.screens.first(where: { $0.displayUUID == display }) {
            return screen
        }
        return NSScreen.screens.first
    }

    // MARK: Dragging

    /// Also checks the button, so a drag that ends without a mouse-up event cannot freeze the dock.
    private var isDragging: Bool { dragOffset != nil && NSEvent.pressedMouseButtons & 1 == 1 }

    /// Follows the pointer in screen coordinates, because the window moves under the gesture.
    private func drag(from start: CGPoint) {
        folders.close()
        previews.close()
        let mouse = NSEvent.mouseLocation
        if dragOffset == nil || dragStart != start {
            let point = NSPoint(x: panel.frame.minX + start.x, y: panel.frame.maxY - start.y)
            stopMagnifying()
            // A magnified icon can be grabbed outside the dock's own area.
            dragOffset = CGSize(width: min(max(point.x - panel.frame.minX, 0), panel.frame.width),
                                height: min(max(point.y - panel.frame.minY, 0), panel.frame.height))
            dragStart = start
        }
        guard let offset = dragOffset else { return }
        panel.setFrameOrigin(NSPoint(x: mouse.x - offset.width, y: mouse.y - offset.height))
    }

    private func endDrag() {
        guard dragOffset != nil else { return }
        dragOffset = nil
        lastInside = Date()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? panel.screen ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let frame = panel.frame
        let x = max(area.minX, min(frame.minX, area.maxX - frame.width)) + frame.width / 2
        let y = max(area.minY, min(frame.minY, area.maxY - frame.height)) + frame.height / 2
        store.update {
            $0.position = DockPosition(display: screen.displayUUID,
                                       x: (x - area.minX) / area.width,
                                       y: (y - area.minY) / area.height)
        }
        // Covers a drop that saves the same position, such as one pushed past a corner again.
        layout(animated: true)
    }

    // MARK: Magnification

    /// Follows the pointer from when it comes onto the dock until it has left and the icons are back to normal.
    func startMagnifying() {
        guard magnifyTimer == nil, store.config.magnifies, !isHidden else { return }
        lastStep = Date()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepMagnification() }
        }
        RunLoop.main.add(timer, forMode: .common)
        magnifyTimer = timer
    }

    /// Puts the icons back to normal at once.
    private func stopMagnifying() {
        magnifyTimer?.invalidate()
        magnifyTimer = nil
        magnifyProgress = 0
        magnifyPoint = nil
        magnifiedAreas = []
        panel.ignoresMouseEvents = isHidden
        guard magnifier.shape != nil else { return }
        magnifier.shape = nil
        panel.setFrame(restFrame, display: true)
        panel.hasShadow = true
        panel.invalidateShadow()
    }

    private func stepMagnification() {
        let elapsed = Date().timeIntervalSince(lastStep)
        lastStep = Date()
        guard store.config.magnifies, !isHidden, let screen = dockScreen else { return stopMagnifying() }
        let mouse = NSEvent.mouseLocation
        let isActive = magnifier.shape != nil
        let isOver = restFrame.contains(mouse) || magnifiedAreas.contains { $0.contains(mouse) }
        let isPressed = NSEvent.pressedMouseButtons != 0
        guard !isDragging else { return }

        let oldPoint = magnifyPoint
        if isMovingDivider && isPressed {
            magnifyPoint = nil
        } else if isPressed || folders.isOpen || RunLoop.main.currentMode == .eventTracking || (previews.isOpen && !isOver) {
            // Keep still for a click, and while something that points at a tile is open.
        } else {
            magnifyPoint = isOver ? along(mouse) : nil
        }
        // Clicks beside a magnified icon belong to whatever is behind the dock.
        if isActive && !isPressed && panel.ignoresMouseEvents == isOver { panel.ignoresMouseEvents = !isOver }

        guard isActive || magnifyPoint != nil else {
            if !isOver { stopMagnifying() }
            return
        }
        // Wait for the dock to arrive if it is still moving.
        guard isActive || (abs(panel.frame.minX - restFrame.minX) < 1 && abs(panel.frame.minY - restFrame.minY) < 1
                           && abs(panel.frame.width - restFrame.width) < 1) else { return }
        let goal: CGFloat = magnifyPoint == nil ? 0 : 1
        let step = min(elapsed, 0.05) / 0.13
        let progress = goal > magnifyProgress ? min(magnifyProgress + step, goal) : max(magnifyProgress - step, goal)
        guard progress != magnifyProgress || magnifyPoint != oldPoint || !isActive else { return }
        magnifyProgress = progress
        if let magnifyPoint { lastPoint = magnifyPoint }
        if goal == 0 && progress == 0 { return stopMagnifying() }
        magnify(on: screen)
    }

    /// Measured from the dock's start at rest, which is its left or its top.
    private func along(_ point: NSPoint) -> CGFloat {
        store.config.isVertical ? restFrame.maxY - point.y : point.x - restFrame.minX
    }

    /// Draws the dock for the current progress, in a window with room around it for the icons to grow into.
    private func magnify(on screen: NSScreen) {
        let vertical = store.config.isVertical
        let tiles = host.rootView.restingTiles(length: vertical ? restFrame.height : restFrame.width)
        let dock = MagnifiedDock(tiles: tiles, at: lastPoint, progress: magnifyProgress, restFrame: restFrame,
                                 area: screen.visibleFrame, isVertical: vertical, size: host.rootView.size,
                                 iconSize: store.config.iconSize)
        // A shadow would have to be worked out again for every step, which is a lot of work for macOS.
        if panel.hasShadow { panel.hasShadow = false }
        magnifier.shape = dock.shape
        if panel.frame != dock.window { panel.setFrame(dock.window, display: false) }
        host.layoutSubtreeIfNeeded()
        magnifiedAreas = dock.areas
    }

    // MARK: Auto-hide

    /// Reading the pointer position on a timer needs no Accessibility permission.
    private func startWatchingMouse() {
        guard hideTimer == nil else { return }
        lastInside = Date()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkMouse() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func checkMouse() {
        guard store.config.autoHide, !isDragging, let screen = dockScreen else { return }
        let mouse = NSEvent.mouseLocation
        let shown = shownFrame(size: restFrame.size, on: screen)
        if isHidden {
            if revealZone(for: shown, on: screen).contains(mouse) {
                lastInside = Date()
                setHidden(false)
            }
        } else if shown.insetBy(dx: -margin * 2, dy: -margin * 2).contains(mouse)
                    || (isMovingDivider && NSEvent.pressedMouseButtons & 1 == 1)
                    || magnifier.shape != nil || folders.isOpen || previews.isOpen || RunLoop.main.currentMode == .eventTracking {
            lastInside = Date()
        } else if Date().timeIntervalSince(lastInside) > 0.6 {
            setHidden(true)
        }
    }

    /// A thin strip along the chosen edge, as long as the dock. Away from an edge, the dock's own area.
    private func revealZone(for shown: NSRect, on screen: NSScreen) -> NSRect {
        guard store.config.position == nil else { return shown }
        let area = screen.visibleFrame
        switch store.config.edge {
        case .bottom: return NSRect(x: shown.minX, y: area.minY - 2, width: shown.width, height: 6)
        case .left: return NSRect(x: area.minX - 2, y: shown.minY, width: 6, height: shown.height)
        case .right: return NSRect(x: area.maxX - 4, y: shown.minY, width: 6, height: shown.height)
        }
    }

    private func setHidden(_ hidden: Bool) {
        if hidden { stopMagnifying() }
        isHidden = hidden
        panel.ignoresMouseEvents = hidden
        layout(animated: true)
    }
}

private extension NSScreen {
    var displayUUID: String? {
        guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
