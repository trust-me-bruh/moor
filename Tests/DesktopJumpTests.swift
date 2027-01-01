import AppKit
import Testing
@testable import Moor

struct FocusClickTests {
    @Test func namesTheWindowAndStaysOutsideIt() {
        let down = DesktopJump.click(on: 0x01020304, isDown: true)
        let up = DesktopJump.click(on: 0x01020304, isDown: false)
        #expect(Array(down[0x3c..<0x40]) == [4, 3, 2, 1])
        #expect(down[0x08] == 1 && up[0x08] == 2)
        let place = down.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0x10, as: CGPoint.self) }
        #expect(place == CGPoint(x: 300_000, y: 300_000))
    }
}

/// Adds a desktop and switches between them, so these run on GitHub only, where Accessibility is allowed.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil
                                            && AXIsProcessTrusted(), "Switches desktops, so it only runs on GitHub"))
struct DesktopJumpTests {
    private let settings = try! SettingsFolder()
    private let editor = "com.apple.TextEdit"

    /// TextEdit has a window on this desktop and one on the other, behind a Finder window. The jump has to go to the
    /// second one both when TextEdit is in front, which macOS treats differently, and when it is not.
    @Test(arguments: [true, false]) func goesToAWindowOnAnotherDesktop(appIsInFront: Bool) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try await addDesktop()
        try await go(to: 0)
        _ = try await openDocument("Here \(appIsInFront)")
        try await go(to: 1)
        let (process, window) = try await openDocument("There \(appIsInFront)")
        NSWorkspace.shared.open(settings.url)
        try await wait("Finder covers the window") { front() != nil && front() != window }

        try await go(to: 0)
        let other = appIsInFront ? editor : "com.apple.finder"
        #expect(try #require(NSRunningApplication.runningApplications(withBundleIdentifier: other).first).activate())
        try await wait("\(other) is in front") { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == other }
        try #require(!WindowRaiser.windows(of: process).contains { WindowRaiser.id(of: $0.element) == window })

        #expect(await DesktopJump.jump(to: window, of: process))
        try await wait("the window is in front") { front() == window }
        try await wait("its app is active") { NSWorkspace.shared.frontmostApplication?.processIdentifier == process }
        // Long enough for macOS to go back, if it were going to.
        try await Task.sleep(for: .seconds(1))
        #expect(front() == window)
        try await go(to: 0)
    }

    @Test func saysWhenThereIsNoSuchWindow() async throws {
        let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        #expect(await !DesktopJump.jump(to: 4_000_000_000, of: finder.processIdentifier))
    }

    private func openDocument(_ name: String) async throws -> (pid_t, CGWindowID) {
        let file = settings.url.appendingPathComponent("\(name).txt")
        try Data(name.utf8).write(to: file)
        let url = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor))
        let before = Set(windows().map(\.id))
        let app = try await NSWorkspace.shared.open([file], withApplicationAt: url, configuration: .init())
        let process = app.processIdentifier
        var found: CGWindowID?
        try await wait("\(name) opens") {
            found = windows().first { $0.process == process && !before.contains($0.id) }?.id
            return found != nil
        }
        return (process, try #require(found))
    }

    /// The windows on this desktop, front to back.
    private func windows() -> [(id: CGWindowID, process: pid_t)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]] ?? []).compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0, let id = window[kCGWindowNumber as String] as? Int,
                  let process = window[kCGWindowOwnerPID as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  (bounds["Height"] as? Double ?? 0) > 100 else { return nil }
            return (CGWindowID(id), pid_t(process))
        }
    }

    private func front() -> CGWindowID? { windows().first?.id }

    // MARK: Mission Control

    private func children(_ element: AXUIElement) -> [AXUIElement] {
        WindowRaiser.value(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    private func find(_ id: String, in element: AXUIElement, depth: Int = 5) -> AXUIElement? {
        if WindowRaiser.value(kAXIdentifierAttribute, of: element) as? String == id { return element }
        guard depth > 0 else { return nil }
        for child in children(element) { if let found = find(id, in: child, depth: depth - 1) { return found } }
        return nil
    }

    /// Part of the Dock up to macOS 26, and of WindowManager from macOS 27.
    private func missionControl(_ id: String) -> AXUIElement? {
        for owner in ["com.apple.dock", "com.apple.WindowManager"] {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first else { continue }
            if let found = find(id, in: WindowRaiser.application(app.processIdentifier)) { return found }
        }
        return nil
    }

    /// Opens it, or closes it if it is open.
    private func toggleMissionControl(open: Bool) async throws {
        guard (missionControl("mc.spaces") != nil) != open else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        try await wait("Mission Control \(open ? "opens" : "closes")") { (missionControl("mc.spaces") != nil) == open }
        try await Task.sleep(for: .seconds(1))
    }

    private func desktops() -> [AXUIElement] { missionControl("mc.spaces.list").map(children) ?? [] }

    private func addDesktop() async throws {
        try await toggleMissionControl(open: true)
        if desktops().count < 2 {
            AXUIElementPerformAction(try #require(missionControl("mc.spaces.add")), kAXPressAction as CFString)
            try await wait("there is a second desktop") { desktops().count == 2 }
        }
        try await toggleMissionControl(open: false)
    }

    private func go(to index: Int) async throws {
        try await toggleMissionControl(open: true)
        let desktops = desktops()
        try #require(desktops.indices.contains(index))
        AXUIElementPerformAction(desktops[index], kAXPressAction as CFString)
        try await wait("Mission Control closes") { missionControl("mc.spaces") == nil }
        try await Task.sleep(for: .seconds(1))
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(15)
        while !isTrue() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(100)) }
        try #require(isTrue(), what)
    }
}
