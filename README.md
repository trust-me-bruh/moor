# Moor

A small second dock for macOS 13 or later. It sits next to Apple's Dock and needs no special permissions, except for window previews if you turn them on.

You build Moor on your own Mac. First install Apple's free Command Line Tools, unless you already have them or Xcode, and wait for the installer to finish:

    xcode-select --install

Then download, build and open Moor in Terminal:

    git clone https://github.com/trust-me-bruh/moor.git
    cd moor
    ./build.sh
    open build/Moor.app

Or let [Homebrew](https://brew.sh) download and build it:

    brew tap trust-me-bruh/moor https://github.com/trust-me-bruh/moor
    brew install --HEAD trust-me-bruh/moor/moor
    open "$(brew --prefix moor)/Moor.app"

To get the latest version later, run `brew upgrade --fetch-HEAD moor` and choose Restart Moor from its menu. macOS forgets the [window preview](#window-previews) permissions on every upgrade.

- Drag apps, files, folders or links onto the dock to add them. Right-click a tile to move or remove it.
- Group apps in folders: right-click an app and choose Move to Folder, or drop apps from Finder onto a folder. Click a folder to open it, and right-click it to rename it or take it apart. These folders exist only in the dock and move nothing on disk.
- Separate tiles with dividers: right-click a tile to add one on either side of it, or choose Add Divider from the dots at the end of the dock. Drag a divider to move it, or right-click it to move or remove it.
- Open apps that are not pinned appear after a divider. Right-click one to keep it in the dock.
- Right-click an open app to quit it. On macOS 15 or later, hold Option to force quit.
- See an open app's windows by resting the pointer on its tile, on the dock or in an open folder, and click one to bring it forward. Turn this on with Show Window Previews from the dots or the menu bar icon. See [Window previews](#window-previews).
- Drag the dock by anything but a divider to put it anywhere, on any display. Position in the menu bar icon puts it back on an edge.
- Make it vertical or horizontal wherever it sits, from the same Position menu or by clicking the dots at the end of the dock. The dots also restart or quit Moor, and show which version and build is running. Icons shrink if the dock would not fit on the display.
- Switch setups with Control-Option-1 to 9, or from the menu bar icon.
- The menu bar icon also has position, icon size, auto-hide, window previews, links, dividers, and the clock and battery widgets.

Settings are saved in `~/Library/Application Support/Moor/config.json`.

## Window previews

Previews need macOS 14 or later and are off until you turn them on. They use two permissions, both in System Settings under Privacy & Security:

- **Screen Recording** lets Moor see the pictures and titles of other apps' windows. Without it there are no previews. Restart Moor after allowing it.
- **Accessibility** lets a click open the exact window you picked, and lets previews include minimized windows. Without it, a click brings the whole app forward.

Pictures are taken only while a preview is opening or open, about once a second. They stay in memory and are never saved or sent anywhere.

`build.sh` signs the app only for this Mac, so macOS sees every new build as a different app and the permissions stop working even though they still look allowed. After a rebuild, clear them and allow Moor again:

    tccutil reset ScreenCapture io.github.jimmy1977.moor
    tccutil reset Accessibility io.github.jimmy1977.moor

## License

[MIT](LICENSE)
