# Moor

A small second dock for macOS 13 or later. It sits next to Apple's Dock and needs no special permissions.

    ./build.sh
    open build/Moor.app

- Drag apps, files, folders or links onto the dock to add them. Right-click a tile to move or remove it.
- Open apps that are not pinned appear after a divider. Right-click one to keep it in the dock.
- Right-click an open app to quit it. On macOS 15 or later, hold Option to force quit.
- Drag the dock to put it anywhere, on any display. Position in the menu bar icon puts it back on an edge.
- Make it vertical or horizontal wherever it sits, from the same Position menu or by clicking the dots at the end of the dock. The dots also restart or quit Moor. Icons shrink if the dock would not fit on the display.
- Switch setups with Control-Option-1 to 9, or from the menu bar icon.
- The menu bar icon also has position, icon size, auto-hide, links, spacers, and the clock and battery widgets.

Settings are saved in `~/Library/Application Support/Moor/config.json`.

## License

[MIT](LICENSE)
