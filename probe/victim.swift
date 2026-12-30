import AppKit
final class D: NSObject, NSApplicationDelegate {
    @objc func hang() { Thread.sleep(forTimeInterval: 15) }
    @objc func quick() {}
}
let a = NSApplication.shared, d = D()
a.delegate = d; a.setActivationPolicy(.regular)
let bar = NSMenu()
for name in ["App", "File"] {
    let m = NSMenu(title: name)
    m.addItem(withTitle: "Hang", action: #selector(D.hang), keyEquivalent: "").target = d
    m.addItem(withTitle: "Quick", action: #selector(D.quick), keyEquivalent: "").target = d
    bar.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = m
}
a.mainMenu = bar
DispatchQueue.main.asyncAfter(deadline: .now() + 120) { exit(0) }
a.run()
