import AppKit

/// Where people can support Moor. Both menus link to it.
enum Sponsor {
    static let title = "Sponsor Moor…"

    static func open() {
        guard let url = URL(string: "https://github.com/sponsors/trust-me-bruh") else { return }
        NSWorkspace.shared.open(url)
    }
}
