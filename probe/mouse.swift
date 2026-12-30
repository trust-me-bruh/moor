import AppKit
// mouse list | mouse move x y | mouse click x y
let a = CommandLine.arguments
func post(_ t: CGEventType, _ p: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(60000) }
if a[1] == "list" {
    for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]] {
        let b = w["kCGWindowBounds"] as! [String: Any], o = w["kCGWindowOwnerName"] as? String ?? ""
        if o == "Moor" { print(b["X"]!, b["Y"]!, b["Width"]!, b["Height"]!, w["kCGWindowLayer"]!) }
    }
} else {
    let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
    let from = CGEvent(source: nil)!.location
    for i in 1...10 { let t = Double(i) / 10; post(.mouseMoved, CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t)) }
    if a[1] == "click" { post(.leftMouseDown, p); post(.leftMouseUp, p) }
}
