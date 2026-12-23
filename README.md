# Moor

A small second dock for macOS 13 or later. It sits next to Apple's Dock and needs no special permissions.

You build Moor on your own Mac. First install Apple's free Command Line Tools, unless you already have them or Xcode, and wait for the installer to finish:

    xcode-select --install

Then download, build and open Moor in Terminal:

    git clone https://github.com/trust-me-bruh/moor.git
    cd moor
    ./build.sh
    open build/Moor.app

- Drag apps, files, folders or links onto the dock to add them. Right-click a tile to move or remove it.
- Group apps in folders: right-click an app and choose Move to Folder, or drop apps from Finder onto a folder. Click a folder to open it, and right-click it to rename it or take it apart. These folders exist only in the dock and move nothing on disk.
- Separate tiles with dividers: right-click a tile to add one on either side of it, or choose Add Divider from the dots at the end of the dock. Drag a divider to move it, or right-click it to move or remove it.
- Open apps that are not pinned appear after a divider. Right-click one to keep it in the dock.
- Right-click an open app to quit it. On macOS 15 or later, hold Option to force quit.
- Drag the dock by anything but a divider to put it anywhere, on any display. Position in the menu bar icon puts it back on an edge.
- Make it vertical or horizontal wherever it sits, from the same Position menu or by clicking the dots at the end of the dock. The dots also restart or quit Moor, and show which version and build is running. Icons shrink if the dock would not fit on the display.
- Switch setups with Control-Option-1 to 9, or from the menu bar icon.
- The menu bar icon also has position, icon size, auto-hide, links, dividers, and the clock and battery widgets.

Settings are saved in `~/Library/Application Support/Moor/config.json`.

## License

[MIT](LICENSE)
