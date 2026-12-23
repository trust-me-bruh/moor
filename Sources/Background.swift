import AppKit
import SwiftUI

/// The dock's background color. Without one, the dock is see-through and follows light and dark mode.
struct DockColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var opacity: Double = 1

    static let presets: [(name: String, color: DockColor)] = [
        ("Black", DockColor(hex: 0x1C1C1E)), ("Gray", DockColor(hex: 0x6E6E73)), ("White", DockColor(hex: 0xF5F5F7)),
        ("Red", DockColor(hex: 0xB3362F)), ("Orange", DockColor(hex: 0xE08A2E)), ("Yellow", DockColor(hex: 0xF2CF5B)),
        ("Green", DockColor(hex: 0x3B7D52)), ("Blue", DockColor(hex: 0x2B5C9E)), ("Purple", DockColor(hex: 0x6A4A9C)),
        ("Pink", DockColor(hex: 0xE59AB5)),
    ]

    private init(hex: Int) {
        func part(_ shift: Int) -> Double { Double(hex >> shift & 0xFF) / 255 }
        (red, green, blue) = (part(16), part(8), part(0))
    }

    init?(_ color: NSColor) {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        // Rounded so the saved settings stay readable. Colors from a wide display can be out of range.
        func part(_ value: CGFloat) -> Double { (Double(min(max(value, 0), 1)) * 1000).rounded() / 1000 }
        (red, green, blue) = (part(color.redComponent), part(color.greenComponent), part(color.blueComponent))
        opacity = part(color.alphaComponent)
    }

    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: opacity) }
    var color: Color { Color(nsColor: nsColor) }

    /// Whether light text and lines suit this color. White is easier to read on strong reds and blues than the
    /// WCAG contrast formula says, so the limit is a little above its break-even point of 0.18.
    var isDark: Bool {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) < 0.25
    }

    /// A small sample for menus.
    var swatch: NSImage {
        let color = nsColor
        return NSImage(size: NSSize(width: 14, height: 14), flipped: false) { area in
            let circle = NSBezierPath(ovalIn: area.insetBy(dx: 1, dy: 1))
            color.setFill()
            circle.fill()
            NSColor.gray.withAlphaComponent(0.6).setStroke()
            circle.stroke()
            return true
        }
    }
}

/// The Background Color choices in the dock's own menu.
struct BackgroundMenu: View {
    @ObservedObject var store: DockStore

    var body: some View {
        let current = store.config.background
        Menu("Background Color") {
            choice("See-Through", isOn: current == nil) { store.setBackground(nil) }
            Divider()
            ForEach(DockColor.presets, id: \.name) { preset in
                Toggle(isOn: Binding(get: { current == preset.color },
                                     set: { _ in store.setBackground(preset.color) })) {
                    Label { Text(preset.name) } icon: { Image(nsImage: preset.color.swatch) }
                }
            }
            Divider()
            choice("Custom…", isOn: store.hasCustomBackground) { BackgroundPicker.shared.open(store) }
        }
    }

    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { _ in action() }))
    }
}

/// Lets the Mac's color picker set the background. The dock changes as you pick.
@MainActor
final class BackgroundPicker: NSObject {
    static let shared = BackgroundPicker()
    private var store: DockStore?

    func open(_ store: DockStore) {
        self.store = store
        let panel = NSColorPanel.shared
        // Setting the starting color must not count as picking it.
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = true
        panel.isContinuous = true
        panel.color = store.config.background?.nsColor ?? DockColor.presets[0].color.nsColor
        panel.setTarget(self)
        panel.setAction(#selector(picked(_:)))
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func picked(_ panel: NSColorPanel) {
        if let color = DockColor(panel.color) { store?.setBackground(color) }
    }
}
