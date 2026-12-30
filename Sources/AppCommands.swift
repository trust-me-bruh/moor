import AppKit

/// One entry of another app's menu bar.
struct AppCommand {
    var title: String
    var key = ""
    /// As Accessibility gives them: 1 is Shift, 2 Option, 4 Control, and 8 means without Command.
    var modifiers = 0
    var identifier = ""
    var isOn = false
    var isEnabled = true
    var children: [AppCommand] = []
    /// Nil in tests.
    var element: AXUIElement?

    private var hasCommand: Bool { !key.isEmpty && modifiers & 8 == 0 }

    /// Command-N with or without other keys, such as New Window, and plain Command-T for New Tab. Going by the keys
    /// works in every language.
    private var makesNew: Bool {
        isEnabled && hasCommand && (key.uppercased() == "N" || key.uppercased() == "T" && modifiers == 0)
    }

    /// The entries of a File menu that make something new. Terminal and others keep theirs in a submenu.
    static func new(in file: [AppCommand]) -> [AppCommand] {
        file.filter { $0.makesNew || $0.children.contains(where: \.makesNew) }
    }

    /// The people in the Profiles menu of Chrome and browsers built on it.
    static func profiles(in menu: [AppCommand]) -> [AppCommand] {
        menu.filter { $0.identifier == profileIdentifier && !$0.title.isEmpty }
    }

    static let profileIdentifier = "switchToProfileFromMenu:"
}

/// Reads the menu bar of an open app and picks from it. Needs Accessibility.
enum AppMenuBar {
    static func commands(of process: pid_t, within limit: TimeInterval = 0.5) -> (new: [AppCommand], profiles: [AppCommand]) {
        guard AXIsProcessTrusted() else { return ([], []) }
        let app = AXUIElementCreateApplication(process)
        // The right-click menu waits for this, so a busy app gets little time and may be left out.
        AXUIElementSetMessagingTimeout(app, 0.25)
        let deadline = Date(timeIntervalSinceNow: limit)
        guard let bar = WindowRaiser.value(kAXMenuBarAttribute, of: app),
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return ([], []) }
        // The Apple menu and the app's own menu come first, then File.
        let menus = children(of: bar as! AXUIElement).dropFirst(2)
        guard let file = menus.first else { return ([], []) }
        let profiles = menus.dropFirst().lazy.map(entries).first { entries in
            Date() < deadline && entries.prefix(3).contains { identifier(of: $0) == AppCommand.profileIdentifier }
        }
        func read(_ entries: [AXUIElement]) -> [AppCommand] {
            entries.compactMap { Date() < deadline ? command($0) : nil }
        }
        return (AppCommand.new(in: read(entries(of: file))), AppCommand.profiles(in: read(profiles ?? [])))
    }

    static func pick(_ command: AppCommand, in process: pid_t) {
        guard let element = command.element else { return }
        // Bring the app forward first, so its new window opens in front.
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(process), kAXFrontmostAttribute as CFString,
                                     kCFBooleanTrue)
        // An app that asks something before it answers counts as slow, not as failed.
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        if result != .success && result != .cannotComplete { NSSound.beep() }
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        WindowRaiser.value(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    /// The entries of the menu that a menu bar title or an entry opens.
    private static func entries(of element: AXUIElement) -> [AXUIElement] {
        children(of: element).first.map(children) ?? []
    }

    private static func identifier(of element: AXUIElement) -> String? {
        WindowRaiser.value(kAXIdentifierAttribute, of: element) as? String
    }

    private static func command(_ element: AXUIElement, withChildren: Bool = true) -> AppCommand {
        func value(_ name: String) -> CFTypeRef? { WindowRaiser.value(name, of: element) }
        return AppCommand(
            title: value(kAXTitleAttribute) as? String ?? "",
            key: value(kAXMenuItemCmdCharAttribute) as? String ?? "",
            modifiers: value(kAXMenuItemCmdModifiersAttribute) as? Int ?? 0,
            identifier: identifier(of: element) ?? "",
            isOn: (value(kAXMenuItemMarkCharAttribute) as? String)?.isEmpty == false,
            isEnabled: value(kAXEnabledAttribute) as? Bool ?? true,
            children: withChildren ? entries(of: element).map { command($0, withChildren: false) } : [],
            element: element)
    }
}
