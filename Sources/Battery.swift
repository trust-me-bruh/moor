import IOKit.ps
import SwiftUI

struct Battery: Equatable {
    /// From 0 to 1.
    var level: Double
    var isCharging: Bool
    var isPluggedIn: Bool

    /// The ring around the dock.
    var ringColor: Color {
        if isCharging || level >= 1 { return .green }
        if level < 0.2 { return .red }
        // macOS often stops charging before 100% to protect the battery, which is as full as it gets then.
        return isPluggedIn ? .green : .orange
    }

    /// Nil on a Mac without a battery.
    static func read() -> Battery? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        return sources.lazy.compactMap {
            (IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]).flatMap(Battery.init)
        }.first
    }
}

extension Battery {
    /// From what macOS says about a power source, which can also be a UPS.
    init?(details: [String: Any]) {
        guard details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let current = details[kIOPSCurrentCapacityKey] as? Int,
              let max = details[kIOPSMaxCapacityKey] as? Int, max > 0 else { return nil }
        self.init(level: Double(current) / Double(max),
                  isCharging: details[kIOPSIsChargingKey] as? Bool ?? false,
                  isPluggedIn: details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
    }
}

/// Keeps the store's battery up to date. macOS says when it changes, such as when the charger is plugged in.
@MainActor
final class BatteryWatcher {
    private let store: DockStore
    private var source: CFRunLoopSource?

    init(store: DockStore) {
        self.store = store
        store.setBattery(.read())
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let watcher = Unmanaged<BatteryWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.store.setBattery(.read()) }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    deinit {
        if let source { CFRunLoopSourceInvalidate(source) }
    }
}

struct BatteryTile: View {
    let size: CGFloat
    let battery: Battery?

    var body: some View {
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
