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
    private var isMovingDivider = false

    private let margin: CGFloat = 8

    init(store: DockStore) {
        self.store = store
        previews = PreviewPopover(store: store)
        folders = FolderPopover(store: store, previews: previews)
        previews.folders = folders
        host = DockHostingView(rootView: DockView(store: store, folders: folders, previews: previews))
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
        let size = fittedSize(on: screen)
        let frame = isHidden ? hiddenFrame(size: size, on: screen) : shownFrame(size: size, on: screen)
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
        let offset = CGSize(width: start.x, height: panel.frame.height - start.y)
        dragOffset = offset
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
        let shown = shownFrame(size: panel.frame.size, on: screen)
        if isHidden {
            if revealZone(for: shown, on: screen).contains(mouse) {
                lastInside = Date()
                setHidden(false)
            }
        } else if shown.insetBy(dx: -margin * 2, dy: -margin * 2).contains(mouse)
                    || (isMovingDivider && NSEvent.pressedMouseButtons & 1 == 1)
                    || folders.isOpen || previews.isOpen || RunLoop.main.currentMode == .eventTracking {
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
