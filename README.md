# Moor

A small second dock for your Mac. It sits next to Apple's Dock and works on macOS 13 or later, on Apple silicon and Intel Macs.

## Install

1. [Download Moor](https://github.com/trust-me-bruh/moor/releases/latest/download/Moor.dmg), open it and double-click Moor. macOS says it could not verify Moor, because Moor is not registered with Apple. Click Done.
2. In System Settings, open Privacy & Security, scroll down to Security and click Open Anyway next to the message about Moor.
3. Click Install.

To update later, click the dots at the end of the dock and choose Update Moor.

Or use [Homebrew](https://brew.sh), which builds it on your Mac:

    brew tap trust-me-bruh/moor https://github.com/trust-me-bruh/moor
    brew install trust-me-bruh/moor/moor
    open "$(brew --prefix moor)/Moor.app"

## What it does

- Holds apps, files, folders and links. Drag them onto the dock to add them.
- Groups apps in folders and separates them with dividers.
- Goes anywhere on any display, vertical or horizontal.
- Shows unread counts, and previews of an app's windows if you turn them on.
- Shows the battery as a ring around the dock.
- Changes size, color and transparency to suit you.
- Keeps several setups, each with its own icons.

Right-click an icon, or click the dots at the end of the dock, to see what you can do. Moor needs no special permissions, except for window previews and app shortcuts if you turn them on.

## More

- [Using Moor](GUIDE.md): every feature, updating and permissions
- [Working on Moor](CONTRIBUTING.md): building, testing, signing and releasing

If you find Moor useful, you can [sponsor its development](https://github.com/sponsors/trust-me-bruh). Moor is free under the [MIT license](LICENSE).
