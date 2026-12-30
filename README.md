# Moor

A small second dock for macOS 13 or later. It sits next to Apple's Dock and needs no special permissions, except for window previews and app shortcuts if you turn them on, and for the song and play controls of Music and Spotify if you allow them.

## Install

The easiest way is to [download Moor](https://github.com/trust-me-bruh/moor/releases/latest/download/Moor.dmg). It runs on Apple silicon and Intel Macs.

1. Open the downloaded `Moor.dmg` and double-click Moor. macOS says it could not verify Moor, because Moor is not registered with Apple. Click Done.
2. In System Settings, open Privacy & Security, scroll down to Security and click Open Anyway next to the message about Moor.
3. Click Install. Moor goes into Applications and opens.

To update, choose Update Moor from the dots at the end of the dock or from the menu bar icon. It downloads the latest release, checks that it is signed by the same developer, and restarts Moor. Your settings stay, and so do the [window preview](#window-previews) permissions. Moor looks for updates only when you choose this.

Versions before 0.12.0 do not have Update Moor. To update those, download Moor again and follow the steps above.

You can also drag Moor onto Applications yourself. When you update that way, quit Moor from its menu first.

### Build it yourself

First install Apple's free Command Line Tools, unless you already have them or Xcode, and wait for the installer to finish:

    xcode-select --install

Then download, build and open Moor in Terminal:

    git clone https://github.com/trust-me-bruh/moor.git
    cd moor
    ./build.sh
    open build/Moor.app

### Homebrew

[Homebrew](https://brew.sh) downloads Moor and builds it on your Mac:

    brew tap trust-me-bruh/moor https://github.com/trust-me-bruh/moor
    brew install trust-me-bruh/moor/moor
    open "$(brew --prefix moor)/Moor.app"

Update Moor tells you when there is a new version, but Homebrew installs it: run `brew upgrade moor` and choose Restart Moor from its menu. If you installed Moor with `--HEAD` before, run `brew uninstall moor` and install it again to switch to released versions. macOS forgets the [window preview](#window-previews) permissions on every upgrade.

## Features

- Drag apps, files, folders or links onto the dock to add them. Hold a tile until it lifts, then drag it to a new place on the dock. Or right-click a tile to move or remove it.
- Group apps in folders: right-click an app and choose Move to Folder, or drop apps from Finder onto a folder. Click a folder to open it, and right-click it to rename it or take it apart. These folders exist only in the dock and move nothing on disk.
- Separate tiles with dividers: right-click a tile to add one on either side of it, or choose Add Divider from the dots at the end of the dock. Drag a divider to move it, or right-click it to move it, remove it or give it a color.
- Open apps that are not pinned appear after a divider. Right-click one to keep it in the dock.
- Right-click an open app to quit it. On macOS 15 or later, hold Option to force quit.
- Right-click an open app for what its own File menu can make: a new tab, window or private window in Chrome and Safari, a new message in Mail, a new note in Notes. Chrome's profiles are listed too. This needs Accessibility. See [App shortcuts](#app-shortcuts).
- See unread counts on the icons of open apps, as in Apple's Dock. A folder adds up the counts of its apps. Turn this off with Show Notification Counts from the dots or the menu bar icon.
- See an open app's windows by resting the pointer on its tile, on the dock or in an open folder, and click one to bring it forward. Turn this on with Show Window Previews from the dots or the menu bar icon. See [Window previews](#window-previews).
- See the song that is playing by resting the pointer on Spotify or Music while it is open, with buttons for the previous song, play or pause, and the next song. It works with or without window previews. Turn it off with Show Now Playing from the dots or the menu bar icon. See [Now playing](#now-playing).
- Drag the dock by anything but a divider, without holding still first, to put it anywhere, on any display. Position in the menu bar icon puts it back on an edge.
- Make it vertical or horizontal wherever it sits, from the same Position menu or by clicking the dots at the end of the dock. The dots also update, restart or quit Moor, and show which version and build is running. Icons shrink if the dock would not fit on the display.
- Icons grow as the pointer moves over them, as with magnification in Apple's Dock. Turn that off with Magnify Icons, from the dots or the menu bar icon. The clock, battery and dividers keep their size.
- See the battery at a glance from the ring around the dock: green while charging, full or plugged in, orange when running on battery, and red below 20% when not charging. A Mac without a battery has no ring.
- Make the dock small, medium or large with Dock Size, from the dots or the menu bar icon.
- Let the wallpaper show through the dock with Transparency, in the same two menus. It works with any background color, and the icons stay solid.
- Give the dock a background color with Background Color, from the dots or the menu bar icon. Pick one from the list, or choose Custom for any color and how see-through it is. The dividers and text turn light or dark to stay clear on it.
- Keep several setups, each with its own tiles. Make and switch them with Setups, from the dots or the menu bar icon, or switch with Control-Option-1 to 9.
- The menu bar icon also has position, dock size, magnification, transparency, background color, auto-hide, notification counts, window previews, now playing, links, dividers, and the clock and battery widgets.

Settings are saved in `~/Library/Application Support/Moor/config.json`. Only one Moor runs at a time, so opening another copy closes the one that is open.

## App shortcuts

The right-click menu of an open app starts with the commands from its own File menu that have the shortcut Command-N, with or without Shift, Option or Control, or Command-T. So they work in most apps and in every language. For Chrome and browsers built on it, the profiles from the Profiles menu follow.

macOS lets Moor read and use other apps' menus only with **Accessibility**, in System Settings under Privacy & Security. Choose Allow App Shortcuts from the dots or the menu bar icon to turn it on. Moor reads an app's menus only when you right-click that app. A very busy app may be too slow to answer, and then its commands are left out.

## Window previews

Previews need macOS 14 or later and are off until you turn them on. They use two permissions, both in System Settings under Privacy & Security:

- **Screen Recording** lets Moor see the pictures and titles of other apps' windows. Without it there are no previews. Restart Moor after allowing it.
- **Accessibility** lets a click open the exact window you picked, and lets previews include minimized windows. Without it, a click brings the whole app forward.

Pictures are taken only while a preview is opening or open, about once a second. They stay in memory and are never saved or sent anywhere.

macOS forgets these permissions after a rebuild unless you set up [signing](#signing).

## Now playing

macOS lets Moor ask Spotify and Music for the song only with **Automation**, in System Settings under Privacy & Security. The first time you rest the pointer on one of them, choose Allow, and macOS asks once for each app. If you turned it down before, Allow opens the right place in System Settings.

Moor asks a player for its song only while you point at it, about once a second. Spotify keeps its covers on its own servers, so Moor downloads the cover of the song shown from there. Nothing is saved.

Since macOS 26, Music does not always answer about songs that are streamed and not in your library. Moor then goes by what Music last announced, so a song that started before Moor did can be missing its title.

## Signing

macOS normally treats every new build as a different app, so any permission you gave Moor stops working after a rebuild. To keep them, run this once and then build again:

    ./setup-signing.sh

It makes a certificate in a small keychain of its own, in `~/Library/Application Support/Moor/signing`, and `build.sh` uses it from then on. It asks for no password and leaves your login keychain alone. The first build signed this way needs its permissions once more, and later ones keep them.

Keep that folder private, because an app signed with its key can use the permissions you gave Moor. Deleting the folder undoes the setup. Moor builds without it too.

If permissions are on in System Settings but do not work, macOS is still holding them for an earlier build. Clear them, then allow Moor again:

    tccutil reset ScreenCapture io.github.jimmy1977.moor
    tccutil reset Accessibility io.github.jimmy1977.moor
    tccutil reset AppleEvents io.github.jimmy1977.moor

## Releasing a version

Homebrew and the download link both give people the latest release, not what is on `develop`.

1. In the last pull request before the release, raise the version in `Info.plist` and set the same one in `Formula/moor.rb`, as `tag: "v0.7.0"`.
2. Merge it and [make the installer](#making-the-installer) from that commit.
3. Publish a GitHub release from the same commit, with that tag and `Moor.dmg` attached. Do this right after merging, because Homebrew cannot install Moor until the tag exists.

## Making the installer

    ./make-installer.sh

This makes `build/Moor.dmg`, for Apple silicon and Intel Macs. Attach it to a GitHub release under that exact name, because the download link above always points to `Moor.dmg` in the latest release.

Make every released installer on a Mac with the same [signing](#signing) certificate. macOS then sees each version as the same app and people keep their permissions when they update. Keep a private backup of the signing folder, because a new certificate makes everyone allow Moor again. Anyone who gets the key could make an app that uses the permissions people gave Moor, so never put it in this repository or on GitHub.

## Tests

Run the unit tests after a change:

    ./test.sh

They cover updating, saved settings, clicking and moving tiles, dividers and folders, notification counts, the battery ring, window previews, now playing, and the dock's size and position. They show no windows and leave your own dock's settings alone. GitHub runs them on every pull request and also builds the app. The ones that click, drag or open a preview need a window on the screen, so they run only there.

Changes reach `develop` only through pull requests. Every pull request also has to raise the version in `Info.plist`, or its check fails. Versions have three numbers and follow [semantic versioning](https://semver.org): raise the middle one for a new feature (0.7.0 to 0.8.0), and the last one for a fix or other small change (0.7.0 to 0.7.1). Run `./check-version.sh` to see whether yours does.

## Support

If you find Moor useful, you can [sponsor its development on GitHub](https://github.com/sponsors/trust-me-bruh), or choose Sponsor Moor from the dots or the menu bar icon.

## License

[MIT](LICENSE)
