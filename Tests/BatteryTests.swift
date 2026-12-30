import IOKit.ps
import SwiftUI
import Testing
@testable import Moor

/// The ring around the dock that shows the battery.
@MainActor
struct BatteryTests {
    let settings: SettingsFolder

    init() throws { settings = try SettingsFolder() }

    @Test(arguments: [
        // Charging is green at any level.
        (0.05, true, true, .green), (0.5, true, true, .green),
        // Full, also right after unplugging.
        (1, false, true, .green), (1, false, false, .green),
        // Plugged in while macOS holds the charge.
        (0.8, false, true, .green), (0.2, false, true, .green),
        // On battery.
        (0.99, false, false, .orange), (0.2, false, false, .orange), (0.19, false, false, .red),
        // The charger cannot keep up.
        (0.19, false, true, .red),
    ] as [(Double, Bool, Bool, Color)])
    func picksTheColor(level: Double, isCharging: Bool, isPluggedIn: Bool, expected: Color) {
        #expect(Battery(level: level, isCharging: isCharging, isPluggedIn: isPluggedIn).ringColor == expected)
    }

    @Test func readsWhatMacOSReports() {
        var details: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSCurrentCapacityKey: 40,
                                      kIOPSMaxCapacityKey: 80, kIOPSIsChargingKey: true,
                                      kIOPSPowerSourceStateKey: kIOPSACPowerValue]
        #expect(Battery(details: details) == Battery(level: 0.5, isCharging: true, isPluggedIn: true))
        details[kIOPSIsChargingKey] = false
        details[kIOPSPowerSourceStateKey] = kIOPSBatteryPowerValue
        #expect(Battery(details: details) == Battery(level: 0.5, isCharging: false, isPluggedIn: false))
        details[kIOPSTypeKey] = kIOPSUPSType
        #expect(Battery(details: details) == nil, "A UPS is not the Mac's battery")
    }

    /// Lays out the dock without a window and looks at the color of its top edge.
    @Test func drawsTheRingWithoutTakingRoom() throws {
        let store = settings.store([app("A"), app("B")])
        let previews = PreviewPopover(store: store)
        let host = NSHostingView(rootView: DockView(store: store, folders: FolderPopover(store: store, previews: previews),
                                                    previews: previews, magnifier: Magnifier()))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        func edge() throws -> NSColor {
            // SwiftUI draws the change on the next pass.
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            let color = picture.colorAt(x: picture.pixelsWide / 2, y: picture.pixelsHigh / Int(size.height))
            return try #require(color?.usingColorSpace(.sRGB))
        }
        let plain = try edge()
        #expect(abs(plain.redComponent - plain.greenComponent) < 0.1, "No battery, no ring")

        store.setBattery(Battery(level: 0.5, isCharging: true, isPluggedIn: true))
        let green = try edge()
        #expect(green.greenComponent > green.redComponent + 0.2)

        store.setBattery(Battery(level: 0.1, isCharging: false, isPluggedIn: false))
        let red = try edge()
        #expect(red.redComponent > red.greenComponent + 0.2)
        #expect(host.fittingSize == size)
    }
}
