import AppKit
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
    private let panel: NSPanel
    private let host: DockHostingView
    private var subscription: AnyCancellable?
    private var screenObserver: NSObjectProtocol?
    private var hideTimer: Timer?
    private var isHidden = false
    private var lastInside = Date()

    private let margin: CGFloat = 8

    init(store: DockStore) {
        self.store = store
        host = DockHostingView(rootView: DockView(store: store))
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
        // The first screen is the one with the menu bar.
        guard let screen = NSScreen.screens.first else { return }
        host.layoutSubtreeIfNeeded()
        let frame = isHidden
            ? hiddenFrame(size: host.fittingSize, on: screen)
            : shownFrame(size: host.fittingSize, on: screen)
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

    /// `visibleFrame` leaves out Apple's Dock and the menu bar, so the two docks do not overlap.
    private func shownFrame(size: CGSize, on screen: NSScreen) -> NSRect {
        let area = screen.visibleFrame
        let origin: NSPoint
        switch store.config.edge {
        case .bottom: origin = NSPoint(x: area.midX - size.width / 2, y: area.minY + margin)
        case .left: origin = NSPoint(x: area.minX + margin, y: area.midY - size.height / 2)
        case .right: origin = NSPoint(x: area.maxX - size.width - margin, y: area.midY - size.height / 2)
        }
        return NSRect(origin: origin, size: size)
    }

    /// Slides a little toward the edge and fades, so it never crosses onto a neighbouring screen.
    private func hiddenFrame(size: CGSize, on screen: NSScreen) -> NSRect {
        let frame = shownFrame(size: size, on: screen)
        switch store.config.edge {
        case .bottom: return frame.offsetBy(dx: 0, dy: -margin)
        case .left: return frame.offsetBy(dx: -margin, dy: 0)
        case .right: return frame.offsetBy(dx: margin, dy: 0)
        }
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
        guard store.config.autoHide, let screen = NSScreen.screens.first else { return }
        let mouse = NSEvent.mouseLocation
        let shown = shownFrame(size: panel.frame.size, on: screen)
        if isHidden {
            if revealZone(for: shown, on: screen).contains(mouse) {
                lastInside = Date()
                setHidden(false)
            }
        } else if shown.insetBy(dx: -margin * 2, dy: -margin * 2).contains(mouse)
                    || RunLoop.main.currentMode == .eventTracking {
            lastInside = Date()
        } else if Date().timeIntervalSince(lastInside) > 0.6 {
            setHidden(true)
        }
    }

    /// A thin strip along the chosen edge, as long as the dock.
    private func revealZone(for shown: NSRect, on screen: NSScreen) -> NSRect {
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
