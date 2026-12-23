import AppKit
import SwiftUI

/// A color for the dock's background or a divider. Without one, the background is frosted and follows light and dark mode.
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

    /// Brighter than the backgrounds, so a thin line stands out.
    static let dividerPresets: [(name: String, color: DockColor)] = [
        ("Red", DockColor(hex: 0xFF453A)), ("Orange", DockColor(hex: 0xFF9F0A)), ("Yellow", DockColor(hex: 0xFFD60A)),
        ("Green", DockColor(hex: 0x30D158)), ("Blue", DockColor(hex: 0x0A84FF)), ("Purple", DockColor(hex: 0xBF5AF2)),
        ("Pink", DockColor(hex: 0xFF6FA5)), ("White", DockColor(hex: 0xFFFFFF)), ("Black", DockColor(hex: 0x000000)),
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

/// A menu of colors, with the default first and any other color last.
struct ColorMenu: View {
    let title: String
    let presets: [(name: String, color: DockColor)]
    let current: DockColor?
    let pick: (DockColor?) -> Void
    let pickCustom: () -> Void

    var body: some View {
        Menu(title) {
            choice("Default", isOn: current == nil) { pick(nil) }
            Divider()
            ForEach(presets, id: \.name) { preset in
                Toggle(isOn: Binding(get: { current == preset.color }, set: { _ in pick(preset.color) })) {
                    Label { Text(preset.name) } icon: { Image(nsImage: preset.color.swatch) }
                }
            }
            Divider()
            choice("Custom…", isOn: current.map { !presets.map(\.color).contains($0) } ?? false, action: pickCustom)
        }
    }

    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { _ in action() }))
    }
}

/// The dock's size and transparency choices, in its own menu.
struct LookMenus: View {
    @ObservedObject var store: DockStore

    var body: some View {
        Menu("Dock Size") {
            ForEach(DockConfig.sizes, id: \.name) { size in
                Toggle(size.name, isOn: Binding(get: { store.config.iconSize == size.iconSize },
                                                set: { _ in store.update { $0.iconSize = size.iconSize } }))
            }
        }
        ColorMenu(title: "Background Color", presets: DockColor.presets, current: store.config.background,
                  pick: { store.setBackground($0) }, pickCustom: { CustomColorPicker.shared.pickBackground(of: store) })
        Menu("Transparency") {
            ForEach(DockConfig.transparencies, id: \.name) { choice in
                Toggle(choice.name, isOn: Binding(get: { store.config.transparency ?? 0 == choice.value },
                                                  set: { _ in store.update { $0.transparency = choice.value } }))
            }
        }
    }
}

/// Draws the frosted layer and the color on it. Icons and text are not part of it, so they stay solid.
struct DockBackground<Outline: InsettableShape>: View {
    let shape: Outline
    let color: DockColor?
    let transparency: Double

    var body: some View {
        let kept = 1 - transparency
        let tint = (color?.opacity ?? 0) * kept
        // The color covers part of the frosted layer, so that layer fades by whatever makes both together let the
        // chosen share of the wallpaper through. Under a solid color it would only make things hazy.
        let frost = transparency == 0 ? 1 : kept * (1 - (color?.opacity ?? 0)) / (1 - tint)
        ZStack {
            shape.fill(.ultraThinMaterial).opacity(frost)
            if let color { shape.fill(color.color).opacity(kept) }
        }
    }
}

/// How strongly text and lines are edged in the opposite shade. The wallpaper shows through a transparent dock, and
/// can be as light or as dark as they are.
private struct EdgeStrength: EnvironmentKey {
    static let defaultValue = 0.0
}

extension EnvironmentValues {
    var edgeStrength: Double {
        get { self[EdgeStrength.self] }
        set { self[EdgeStrength.self] = newValue }
    }
}

private struct Edged: ViewModifier {
    @Environment(\.edgeStrength) private var strength
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shade = (colorScheme == .dark ? Color.black : Color.white).opacity(strength)
        content.shadow(color: shade, radius: 1).shadow(color: shade, radius: 1)
    }
}

extension View {
    /// Keeps text and lines clear on a transparent dock.
    func edged() -> some View { modifier(Edged()) }
}

/// Lets the Mac's color picker set a color. The dock changes as you pick.
@MainActor
final class CustomColorPicker: NSObject {
    static let shared = CustomColorPicker()
    private var onPick: ((DockColor) -> Void)?

    func pickBackground(of store: DockStore) {
        open(at: store.config.background ?? DockColor.presets[0].color, withOpacity: true) { store.setBackground($0) }
    }

    func pickColor(of divider: DockItem, in store: DockStore) {
        open(at: divider.color ?? DockColor.dividerPresets[0].color, withOpacity: false) {
            store.setColor($0, of: divider)
        }
    }

    private func open(at color: DockColor, withOpacity: Bool, onPick: @escaping (DockColor) -> Void) {
        let panel = NSColorPanel.shared
        // Setting the starting color must not count as picking it.
        panel.setTarget(nil)
        panel.setAction(nil)
        self.onPick = onPick
        panel.showsAlpha = withOpacity
        panel.isContinuous = true
        panel.color = color.nsColor
        panel.setTarget(self)
        panel.setAction(#selector(picked(_:)))
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func picked(_ panel: NSColorPanel) {
        if let color = DockColor(panel.color) { onPick?(color) }
    }
}
