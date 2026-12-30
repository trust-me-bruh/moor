import AppKit
setbuf(stdout, nil)
let pid = pid_t(CommandLine.arguments[1])!, everywhere = CommandLine.arguments[2] == "all"
print("PROVE trusted", AXIsProcessTrusted(), "limit on", everywhere ? "everything" : "the app only")
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(everywhere ? AXUIElementCreateSystemWide() : app, everywhere ? 1 : 0.25)
func get(_ n: String, _ e: AXUIElement) -> (AXError, CFTypeRef?) { var r: CFTypeRef?; let s = AXUIElementCopyAttributeValue(e, n as CFString, &r); return (s, r) }
func kids(_ e: AXUIElement) -> [AXUIElement] { get(kAXChildrenAttribute, e).1 as? [AXUIElement] ?? [] }
func time(_ what: String, _ f: () -> AXError) { let t = Date(); let e = f(); print("PROVE  \(what): \(String(format: "%.2f", Date().timeIntervalSince(t))) s, result \(e.rawValue)") }
let bar = get(kAXMenuBarAttribute, app).1 as! AXUIElement
let items = kids(kids(kids(bar).last!).first!)
print("PROVE  items", items.map { get(kAXTitleAttribute, $0).1 as? String ?? "?" })
kill(pid, SIGSTOP)
time("stopped, read app") { get(kAXWindowsAttribute, app).0 }
time("stopped, read item") { get(kAXTitleAttribute, items[1]).0 }
time("stopped, press item") { AXUIElementPerformAction(items[1], kAXPressAction as CFString) }
kill(pid, SIGCONT); sleep(2)
time("answering, press quick item") { AXUIElementPerformAction(items[1], kAXPressAction as CFString) }
time("answering, press item that takes 15 s") { AXUIElementPerformAction(items[0], kAXPressAction as CFString) }
time("busy, read item") { get(kAXTitleAttribute, items[1]).0 }
