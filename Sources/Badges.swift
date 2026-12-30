import AppKit
import SwiftUI

/// The unread counts that apps put on their icons, such as "3" on Mail.
enum Badge {
    /// One badge for a whole folder: the counts added up, or a dot when its apps only show signs without a number.
    static func combined(_ labels: [String]) -> String? {
        guard labels.count > 1 else { return labels.first }
        let counts = labels.compactMap { Int($0) }
        return counts.isEmpty ? "•" : String(counts.reduce(0, +))
    }

    /// The text in what macOS keeps about an app's badge. Apps without one have nothing there, or an empty text.
    static func label(in status: Any?) -> String? {
        guard let text = (status as? [String: Any])?["label"] as? String else { return nil }
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? nil : label
    }
}

/// Asks macOS for the badge of an open app. This needs no permission. There is no public call for it, so it is looked
/// up by name, and there are no badges if a later macOS takes it away.
enum BadgeReader {
    private typealias FindApp = @convention(c) (CFAllocator?, pid_t) -> Unmanaged<CFTypeRef>?
    private typealias CopyInfo = @convention(c) (Int32, CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?

    private static let findApp = find("_LSASNCreateWithPid", as: FindApp.self)
    private static let copyInfo = find("_LSCopyApplicationInformationItem", as: CopyInfo.self)
    /// Stands for the session of whoever is logged in.
    private static let session: Int32 = -2

    static var isAvailable: Bool { findApp != nil && copyInfo != nil }

    static func label(of process: pid_t) -> String? {
        guard let findApp, let copyInfo, let app = findApp(nil, process)?.takeRetainedValue() else { return nil }
        return Badge.label(in: copyInfo(session, app, "StatusLabel" as CFString)?.takeRetainedValue())
    }

    private static func find<Function>(_ name: String, as type: Function.Type) -> Function? {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        return dlsym(everywhere, name).map { unsafeBitCast($0, to: type) }
    }
}

/// Keeps the store's badges up to date. macOS does not tell other apps when a badge changes, so this looks regularly.
@MainActor
final class BadgeWatcher {
    private let store: DockStore
    private var timer: Timer?

    /// Tests look more often and use counts of their own.
    init(store: DockStore, every interval: TimeInterval = 2, reading read: @escaping (pid_t) -> String? = BadgeReader.label) {
        self.store = store
        store.refreshBadges(reading: read)
        guard BadgeReader.isAvailable else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.refreshBadges(reading: read) }
        }
        timer.tolerance = interval / 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit { timer?.invalidate() }
}

/// The red mark on the corner of an icon. It takes no room of its own.
struct BadgeMark: View {
    let label: String
    /// The icon's size, which can be magnified.
    let size: CGFloat

    var body: some View {
        let height = max(size * 0.36, 12)
        Text(label)
            .font(.system(size: height * 0.68, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, height * 0.28)
            .frame(minWidth: height)
            .frame(height: height)
            .background(Color(red: 0.93, green: 0.2, blue: 0.18), in: Capsule())
            .shadow(color: .black.opacity(0.3), radius: 1, y: 0.5)
            // A long text is cut short rather than covering the icon beside it.
            .frame(maxWidth: size, alignment: .trailing)
            .offset(x: size * 0.06, y: -size * 0.05)
            .allowsHitTesting(false)
    }
}

extension View {
    func badge(_ label: String?, size: CGFloat) -> some View {
        overlay(alignment: .topTrailing) {
            if let label { BadgeMark(label: label, size: size) }
        }
    }
}
