import AppKit

/// Goes to a window in another Space. Needs Accessibility.
///
/// Apps leave such windows out of the list they give Accessibility, but they do hand over the window that has the
/// focus. So this gives it the focus first, which does not change what is on the screen, and then raises it, which makes
/// macOS go to its Space. macOS has no public way to do the first part, so the functions are looked up by name. If they
/// ever go away, the jump fails and nothing else changes.
enum DesktopJump {
    private typealias FindProcess = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> Int32
    private typealias PostEvent = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>,
                                                  UnsafeMutablePointer<UInt8>) -> Int32

    private static let functions: (FindProcess, SetFront, PostEvent)? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let find = dlsym(everywhere, "GetProcessForPID"),
              let setFront = dlsym(library, "_SLPSSetFrontProcessWithOptions"),
              let post = dlsym(library, "SLPSPostEventRecordTo") else { return nil }
        return (unsafeBitCast(find, to: FindProcess.self), unsafeBitCast(setFront, to: SetFront.self),
                unsafeBitCast(post, to: PostEvent.self))
    }()

    private static let asUser: UInt32 = 0x200
    private static let withoutWindows: UInt32 = 0x400

    /// Whether the window came forward. Takes up to about a second to find out that it did not.
    static func jump(to window: CGWindowID, of process: pid_t) async -> Bool {
        guard functions != nil, await stepAside(for: process), focus(window, of: process) else { return false }
        let app = WindowRaiser.application(process)
        let end = ContinuousClock.now + .seconds(1)
        while ContinuousClock.now < end, !Task.isCancelled {
            if let focused = WindowRaiser.value(kAXFocusedWindowAttribute, of: app),
               CFGetTypeID(focused) == AXUIElementGetTypeID(),
               WindowRaiser.id(of: focused as! AXUIElement) == window {
                return WindowRaiser.raise(focused as! AXUIElement, of: process)
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    /// An app that is already in front keeps the focus where it is, so Moor goes in front for a moment.
    private static func stepAside(for process: pid_t) async -> Bool {
        guard await isInFront(process) else { return true }
        guard let (find, setFront, _) = functions else { return false }
        var moor = ProcessSerialNumber()
        guard find(getpid(), &moor) == 0, setFront(&moor, 0, withoutWindows) == 0 else { return false }
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(25))
            if await !isInFront(process) { return true }
        }
        return false
    }

    @MainActor private static func isInFront(_ process: pid_t) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == process
    }

    private static func focus(_ window: CGWindowID, of process: pid_t) -> Bool {
        guard let (find, setFront, post) = functions else { return false }
        var app = ProcessSerialNumber()
        guard find(process, &app) == 0, setFront(&app, window, asUser) == 0 else { return false }
        for isDown in [true, false] {
            var record = click(on: window, isDown: isDown)
            guard post(&app, &record) == 0 else { return false }
        }
        return true
    }

    /// A click that tells the app which window is meant. It is far outside the window, so it presses nothing in it.
    static func click(on window: CGWindowID, isDown: Bool) -> [UInt8] {
        // The record says it is 0xf8 bytes long, but some versions of macOS read a little further.
        var record = [UInt8](repeating: 0, count: 0x100)
        func put<Value>(_ value: Value, at place: Int) {
            withUnsafeBytes(of: value) { record.replaceSubrange(place..<place + $0.count, with: $0) }
        }
        let farAway = CGPoint(x: 300_000, y: 300_000)
        record[0x04] = 0xf8
        record[0x08] = isDown ? 1 : 2
        record[0x3a] = 0x10
        put(farAway, at: 0x10)
        put(farAway, at: 0x20)
        put(window, at: 0x3c)
        return record
    }
}
