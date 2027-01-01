# Using Moor

How to install Moor and everything it can do.

## Install

1. [Download Moor](https://github.com/trust-me-bruh/moor/releases/latest/download/Moor.dmg), open it and double-click Moor. macOS says it could not verify Moor, because Moor is not registered with Apple. Click Done.
2. In System Settings, open Privacy & Security, scroll down to Security and click Open Anyway next to the message about Moor.
3. Click Install.

Or use [Homebrew](https://brew.sh), which builds it on your Mac:

    brew tap trust-me-bruh/moor https://github.com/trust-me-bruh/moor
    brew install trust-me-bruh/moor/moor
    open "$(brew --prefix moor)/Moor.app"

## Features

- Drag apps, files, folders or links onto the dock to add them. Hold a tile until it lifts, then drag it to a new place on the dock. Or right-click a tile to move or remove it.
- Group apps in folders: right-click an app and choose Move to Folder, or drop apps from Finder onto a folder. Click a folder to open it, and right-click it to rename it or take it apart. These folders exist only in the dock and move nothing on disk.
- Separate tiles with dividers: right-click a tile to add one on either side of it, or choose Add Divider from the dots at the end of the dock. Drag a divider to move it, or right-click it to move it, remove it or give it a color.
- Open apps that are not pinned appear after a divider. Right-click one to keep it in the dock.
- Right-click an open app to quit it. On macOS 15 or later, hold Option to force quit.
- Reopen the app that quit last with Reopen, from the dots or the menu bar icon. It names the app and goes away once the app is open again.
- Right-click an open app for what its own File menu can make: a new tab, window or private window in Chrome and Safari, a new message in Mail, a new note in Notes. Chrome's profiles are listed too. This needs Accessibility. See [App shortcuts](#app-shortcuts).
- See unread counts on the icons of open apps, as in Apple's Dock. A folder adds up the counts of its apps. Turn this off with Show Notification Counts from the dots or the menu bar icon.
- See an open app's windows by resting the pointer on its tile, on the dock or in an open folder, and click one to bring it forward. Turn this on with Show Window Previews from the dots or the menu bar icon. See [Window previews](#window-previews).
- See today's events by resting the pointer on the clock or battery widget, from every calendar on your Mac, including Google and Microsoft 365. Turn this on with Show Today's Events from the dots or the menu bar icon. See [Today's events](#todays-events).
- Drag the dock by anything but a divider, without holding still first, to put it anywhere, on any display. Position in the menu bar icon puts it back on an edge.
- Make it vertical or horizontal wherever it sits, from the same Position menu or by clicking the dots at the end of the dock. The dots also update, restart or quit Moor, and show which version and build is running. Icons shrink if the dock would not fit on the display.
- Icons grow as the pointer moves over them, as with magnification in Apple's Dock. Turn that off with Magnify Icons, from the dots or the menu bar icon. The clock, battery and dividers keep their size.
- See the battery at a glance from the ring around the dock: green while charging, full or plugged in, orange when running on battery, and red below 20% when not charging. A Mac without a battery has no ring.
- Make the dock small, medium or large with Dock Size, from the dots or the menu bar icon.
- Let the wallpaper show through the dock with Transparency, in the same two menus. It works with any background color, and the icons stay solid.
- Give the dock a background color with Background Color, from the dots or the menu bar icon. Pick one from the list, or choose Custom for any color and how see-through it is. The dividers and text turn light or dark to stay clear on it.
- Keep several setups, each with its own tiles. Make and switch them with Setups, from the dots or the menu bar icon, or switch with Control-Option-1 to 9.
- The menu bar icon also has position, dock size, magnification, transparency, background color, auto-hide, notification counts, window previews, today's events, links, dividers, and the clock and battery widgets.

Settings are saved in `~/Library/Application Support/Moor/config.json`. Only one Moor runs at a time, so opening another copy closes the one that is open.

## Updating

To update, choose Update Moor from the dots at the end of the dock or from the menu bar icon. It downloads the latest release, checks that it is signed by the same developer, and restarts Moor. Your settings stay, and so do the [window preview](#window-previews) permissions. Moor looks for updates only when you choose this.

Versions before 0.12.0 do not have Update Moor. To update those, download Moor again and follow the [install steps](#install).

You can also drag Moor onto Applications yourself. When you update that way, quit Moor from its menu first.

### With Homebrew

Update Moor tells you when there is a new version, but Homebrew installs it: run `brew upgrade moor` and choose Restart Moor from its menu. If you installed Moor with `--HEAD` before, run `brew uninstall moor` and install it again to switch to released versions. macOS forgets the [window preview](#window-previews) permissions on every upgrade.

## App shortcuts

The right-click menu of an open app starts with the commands from its own File menu that have the shortcut Command-N, with or without Shift, Option or Control, or Command-T. So they work in most apps and in every language. For Chrome and browsers built on it, the profiles from the Profiles menu follow.

macOS lets Moor read and use other apps' menus only with **Accessibility**, in System Settings under Privacy & Security. Choose Allow App Shortcuts from the dots or the menu bar icon to turn it on. Moor reads an app's menus only when you right-click that app. A very busy app may be too slow to answer, and then its commands are left out.

## Window previews

Previews need macOS 14 or later and are off until you turn them on. They use two permissions, both in System Settings under Privacy & Security:

- **Screen Recording** lets Moor see the pictures and titles of other apps' windows. Without it there are no previews. Restart Moor after allowing it.
- **Accessibility** lets a click open the exact window you picked, and lets previews include minimized windows. Without it, a click brings the whole app forward.

Pictures are taken only while a preview is opening or open, about once a second. They stay in memory and are never saved or sent anywhere.

macOS forgets these permissions after a rebuild unless you set up [signing](CONTRIBUTING.md#signing).

## Today's events

Moor shows the calendars that macOS syncs, so it needs no sign-in of its own. To add Google or Microsoft 365, where Teams meetings are, open System Settings, choose Internet Accounts, add the account and leave Calendars on. Microsoft 365 is called Microsoft Exchange there. Calendars that show up in Apple's Calendar app show up in Moor.

This is off until you turn it on. macOS then asks to give Moor full access to your calendars, because it has no permission for only reading them. Moor changes nothing in them. It reads today's events only when the list opens, and they are never saved or sent anywhere. Canceled events and ones you declined are left out.

A work or school account may need your organization's help. Microsoft has begun turning off the connection that Apple's calendar sync uses, and an administrator has to [allow Apple Internet Accounts](https://support.apple.com/en-gb/149092) to keep it working. Microsoft ends it for everyone on April 1, 2027, and Apple says a later update to macOS 27 will replace it.

## Permissions that stop working

If permissions are on in System Settings but do not work, macOS is still holding them for an earlier build. Clear them, then allow Moor again:

    tccutil reset ScreenCapture io.github.jimmy1977.moor
    tccutil reset Accessibility io.github.jimmy1977.moor
    tccutil reset Calendar io.github.jimmy1977.moor
