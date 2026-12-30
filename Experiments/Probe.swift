// Throwaway experiment: which desktop is a window on, and can Moor jump to it?
import AppKit
import ApplicationServices

setbuf(stdout, nil)
let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
func sym<T>(_ name: String, _ type: T.Type) -> T? {
    guard let p = dlsym(sky, name) ?? dlsym(everywhere, name) else { print("MISSING \(name)"); return nil }
    return unsafeBitCast(p, to: type)
}
typealias ConnF = @convention(c) () -> Int32
typealias SpacesForF = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
typealias ManagedF = @convention(c) (Int32) -> Unmanaged<CFArray>?
typealias GetWinF = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
typealias TokenF = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
typealias PSNF = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
typealias FrontF = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> Int32
typealias PostF = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> Int32
let conn = sym("CGSMainConnectionID", ConnF.self)!()
let spacesFor = sym("CGSCopySpacesForWindows", SpacesForF.self)
let managed = sym("CGSCopyManagedDisplaySpaces", ManagedF.self)
let getWin = sym("_AXUIElementGetWindow", GetWinF.self)
let fromToken = sym("_AXUIElementCreateWithRemoteToken", TokenF.self)
let psnFor = sym("GetProcessForPID", PSNF.self)
let setFront = sym("_SLPSSetFrontProcessWithOptions", FrontF.self)
let postRecord = sym("SLPSPostEventRecordTo", PostF.self)

struct Desk { let id: Int; let type: Int; let number: Int? }
func desks() -> (all: [Desk], current: Int) {
    var out: [Desk] = [], n = 0, cur = 0
    for d in managed?(conn)?.takeRetainedValue() as? [[String: Any]] ?? [] {
        cur = (d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int ?? 0
        for s in d["Spaces"] as? [[String: Any]] ?? [] {
            let t = s["type"] as? Int ?? -1
            if t == 0 { n += 1 }
            out.append(Desk(id: s["ManagedSpaceID"] as? Int ?? 0, type: t, number: t == 0 ? n : nil))
        }
    }
    return (out, cur)
}
func name(_ id: Int) -> String {
    guard let d = desks().all.first(where: { $0.id == id }) else { return "unknown(\(id))" }
    return d.number.map { "Desktop \($0)" } ?? "full screen(type \(d.type))"
}
func holding(_ w: CGWindowID) -> [Int] { spacesFor?(conn, 7, [w] as CFArray)?.takeRetainedValue() as? [Int] ?? [] }

func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? {
    var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
}
func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, "AXChildren") as? [AXUIElement] ?? [] }
func find(_ e: AXUIElement, _ id: String, _ depth: Int = 6) -> AXUIElement? {
    if attr(e, "AXIdentifier") as? String == id { return e }
    if depth == 0 { return nil }
    for k in kids(e) { if let f = find(k, id, depth - 1) { return f } }
    return nil
}
func axID(_ e: AXUIElement) -> CGWindowID? { var w: CGWindowID = 0; return getWin?(e, &w) == .success ? w : nil }
func pid(_ bundle: String) -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier }
func nap(_ s: Double) { RunLoop.main.run(until: Date() + s) }

struct Win { let id: CGWindowID; let title: String; let on: Bool; let pid: pid_t; let h: Int }
func wins(_ p: pid_t? = nil) -> [Win] {
    (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
        guard w["kCGWindowLayer"] as? Int == 0, let o = w["kCGWindowOwnerPID"] as? Int, p == nil || pid_t(o) == p,
              let b = w["kCGWindowBounds"] as? [String: Any], let h = b["Height"] as? Int, h > 100 else { return nil }
        return Win(id: CGWindowID(w["kCGWindowNumber"] as! Int), title: w["kCGWindowName"] as? String ?? "", on: w["kCGWindowIsOnscreen"] as? Bool ?? false, pid: pid_t(o), h: h)
    }
}
func missionControl() -> AXUIElement? {
    let dock = AXUIElementCreateApplication(pid("com.apple.dock")!)
    if find(dock, "mc.spaces") == nil {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        for _ in 0..<30 { nap(0.2); if find(dock, "mc.spaces") != nil { break } }
        nap(0.8)
    }
    return find(dock, "mc.spaces")
}
func closeMC() {
    let dock = AXUIElementCreateApplication(pid("com.apple.dock")!)
    if find(dock, "mc.spaces") != nil { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")); nap(1.5) }
}
func go(_ index: Int) {   // 0-based place in Mission Control's row
    for _ in 0..<3 {
        let (all, cur) = desks()
        if all.indices.contains(index), all[index].id == cur { return }
        if let mc = missionControl(), let list = find(mc, "mc.spaces.list"), kids(list).count > index {
            AXUIElementPerformAction(kids(list)[index], "AXPress" as CFString); nap(2)
        }
        closeMC()
    }
}
func layout() {
    print("desktops:", desks().all.map { "\($0.id)=\(name($0.id))" }, "current:", name(desks().current))
}
func bruteForce(_ p: pid_t, _ target: CGWindowID, limit: Double = 1) -> AXUIElement? {
    let start = Date(); var id: UInt64 = 0
    while Date().timeIntervalSince(start) < limit {
        var token = Data()
        withUnsafeBytes(of: p) { token.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(0)) { token.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(0x636f636f)) { token.append(contentsOf: $0) }
        withUnsafeBytes(of: id) { token.append(contentsOf: $0) }
        if let e = fromToken?(token as CFData)?.takeRetainedValue(), axID(e) == target, attr(e, "AXRole") as? String == "AXWindow" {
            print("    token found id \(id) after \(Int(Date().timeIntervalSince(start) * 1000)) ms"); return e
        }
        id += 1
    }
    print("    token NOT found, reached id \(id)"); return nil
}
func front(_ p: pid_t, _ w: CGWindowID) {
    var psn = ProcessSerialNumber(); _ = psnFor?(p, &psn)
    let r = setFront?(&psn, w, 0x200) ?? -1; if r != 0 { print("    setFront error \(r)") }
}
func makeKey(_ p: pid_t, _ w: CGWindowID) {
    var psn = ProcessSerialNumber(); _ = psnFor?(p, &psn)
    var b = [UInt8](repeating: 0, count: 0x100)
    b[4] = 0xf8; b[0x3a] = 0x10
    withUnsafeBytes(of: w) { for (i, x) in $0.enumerated() { b[0x3c + i] = x } }
    var far = CGPoint(x: 300000, y: 300000)
    withUnsafeBytes(of: &far) { for (i, x) in $0.enumerated() { b[0x10 + i] = x; b[0x20 + i] = x } }
    b[8] = 1; _ = postRecord?(&psn, &b); b[8] = 2; _ = postRecord?(&psn, &b)
}
func raise(_ e: AXUIElement) {
    AXUIElementSetAttributeValue(e, "AXMain" as CFString, kCFBooleanTrue)
    AXUIElementPerformAction(e, "AXRaise" as CFString)
}
func jump(_ way: String, _ p: pid_t, _ w: Win) {
    let app = AXUIElementCreateApplication(p)
    switch way {
    case "activate": NSRunningApplication(processIdentifier: p)?.activate(options: [])
    case "front": front(p, w.id)
    case "front+key": front(p, w.id); makeKey(p, w.id)
    case "token": if let e = bruteForce(p, w.id) { raise(e); AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue) }
    case "front+key+token": front(p, w.id); makeKey(p, w.id); if let e = bruteForce(p, w.id) { raise(e) }
    case "first+raise", "raise twice", "raise+front":
        guard let e = bruteForce(p, w.id) else { return }
        let start = Date()
        if way == "first+raise" { AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue); raise(e); return }
        raise(e); AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
        while Date().timeIntervalSince(start) < 2, wins(p).first(where: { $0.id == w.id })?.on != true { nap(0.03) }
        print("    on screen after \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        if way == "raise+front" { front(p, w.id) } else { raise(e) }
    case "menu":
        guard let bar = attr(app, "AXMenuBar") else { return print("    no menu bar") }
        for m in kids(bar as! AXUIElement) where attr(m, "AXTitle") as? String == "Window" {
            for i in kids(m).flatMap(kids) where (attr(i, "AXTitle") as? String).map({ !$0.isEmpty && w.title.hasPrefix($0) || $0.hasPrefix(w.title) && !w.title.isEmpty }) == true {
                print("    pressing menu item", attr(i, "AXTitle") as? String ?? ""); AXUIElementPerformAction(i, "AXPress" as CFString)
                AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue); return
            }
        }
        print("    no menu item")
    default: fatalError(way)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
print("\n### \(args.joined(separator: " "))  accessibility=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess())")
switch args[0] {
case "add":
    if let mc = missionControl(), let add = find(mc, "mc.spaces.add") {
        for _ in 0..<Int(args[1])! { print("add:", AXUIElementPerformAction(add, "AXPress" as CFString).rawValue); nap(1.2) }
    } else { print("no Mission Control add button") }
    closeMC(); layout()
case "raw": print(managed?(conn)?.takeRetainedValue() as Any)
case "names":
    if let mc = missionControl(), let list = find(mc, "mc.spaces.list") {
        print("Mission Control says:", kids(list).map { "\(attr($0, "AXTitle") as? String ?? "-")/\(attr($0, "AXDescription") as? String ?? "-")" })
    }
    closeMC(); layout()
case "go": go(Int(args[1])!); layout()
case "map":     // Moor's answer for every window, against what is really on screen in each desktop
    let ids = args.dropFirst().compactMap(pid)
    let said = Dictionary(uniqueKeysWithValues: wins().filter { ids.contains($0.pid) }.map { ($0.id, holding($0.id)) })
    var seen: [CGWindowID: [Int]] = [:]
    for i in desks().all.indices { go(i); nap(0.5); for w in wins() where w.on && ids.contains(w.pid) { seen[w.id, default: []].append(desks().current) } }
    for w in wins().filter({ ids.contains($0.pid) }) {
        let a = said[w.id] ?? [], b = seen[w.id] ?? []
        print(a.sorted() == b.sorted() ? "OK " : "DIFF", w.id, "'\(w.title)' asked:", a.map(name), "seen:", b.map(name))
    }
    go(0)
case "fullscreen":
    let p = pid(args[1])!
    if let w = attr(AXUIElementCreateApplication(p), "AXFocusedWindow") { print("full screen:", AXUIElementSetAttributeValue(w as! AXUIElement, "AXFullScreen" as CFString, kCFBooleanTrue).rawValue) }
    nap(3); layout()
case "diag":
    func tree(_ e: AXUIElement, _ d: Int, _ pad: String) {
        print(pad, attr(e, "AXRole") as? String ?? "-", attr(e, "AXIdentifier") as? String ?? "", attr(e, "AXTitle") as? String ?? "", attr(e, "AXDescription") as? String ?? "")
        if d > 0 { kids(e).prefix(12).forEach { tree($0, d - 1, pad + "  ") } }
    }
    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")); nap(4)
    for a in NSWorkspace.shared.runningApplications { print(a.processIdentifier, a.bundleIdentifier ?? "-", a.isActive ? "ACTIVE" : "") }
    for b in ["com.apple.dock", "com.apple.WindowManager"] { if let p = pid(b) { print("==", b); tree(AXUIElementCreateApplication(p), 7, "") } }
case "scan": _ = bruteForce(pid(args[1])!, 4_000_000_000); _ = bruteForce(pid("com.apple.finder")!, 4_000_000_000)
case "jump":    // jump <bundle> <from: finder|self> <rounds> ways...
    let p = pid(args[1])!, app = AXUIElementCreateApplication(p)
    let home = desks().all[0].id
    for way in args.dropFirst(4) {
        var ok = 0, total = 0
        for round in 0..<Int(args[3])! {
            for t in wins(p) where !t.title.isEmpty && !holding(t.id).contains(home) && !holding(t.id).isEmpty {
                if let cover = pid("com.apple.TextEdit"), cover != p, let place = desks().all.firstIndex(where: { holding(t.id).contains($0.id) }) {
                    go(place)   // Put another app's window over the one to jump to.
                    if let c = wins(cover).first(where: { $0.on }), let e = bruteForce(cover, c.id) { raise(e); front(cover, c.id); nap(0.5) }
                    print("    covered by", wins().first { $0.on }?.title ?? "-")
                }
                go(0)
                if args[2] == "finder" { NSRunningApplication(processIdentifier: pid("com.apple.finder")!)?.activate(options: []) }
                else if let here = wins(p).first(where: { $0.on }) { front(p, here.id); makeKey(p, here.id) }
                nap(1)
                let before = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-", start = name(desks().current), was = holding(t.id).map(name)
                jump(way, p, t); nap(2.5)
                let shown = wins(p).first { $0.id == t.id }?.on == true
                let topWin = wins().first { $0.on }, top = topWin?.id == t.id
                let isFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == p
                let focus = attr(app, "AXFocusedWindow").flatMap { axID($0 as! AXUIElement) }
                total += 1; let good = shown && top && isFront && (focus == t.id || !AXIsProcessTrusted()); if good { ok += 1 }
                print(good ? "OK  " : "FAIL", way, "#\(round) '\(t.title)' on", holding(t.id).map(name), "| from", start, before, "| now", name(desks().current), "shown=\(shown) top=\(top) appFront=\(isFront) focused=\(focus == t.id)")
                if !top, let w = topWin { print("    on top instead: \(w.id) '\(w.title)' h=\(w.h) \(NSRunningApplication(processIdentifier: w.pid)?.bundleIdentifier ?? "-")") }
            }
        }
        print("RESULT \(way) from \(args[2]) \(args[1]): \(ok)/\(total)")
    }
    go(0)
default: fatalError()
}
