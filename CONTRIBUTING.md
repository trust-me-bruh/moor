# Working on Moor

How to build, test, sign and release Moor. To install and use it, see [Using Moor](GUIDE.md).

## Building

First install Apple's free Command Line Tools, unless you already have them or Xcode, and wait for the installer to finish:

    xcode-select --install

Then download, build and open Moor in Terminal:

    git clone https://github.com/trust-me-bruh/moor.git
    cd moor
    ./build.sh
    open build/Moor.app

## Tests

Run the unit tests after a change:

    ./test.sh

They cover updating, saved settings, clicking and moving tiles, dividers and folders, notification counts, the battery ring, window previews, today's events, and the dock's size and position. They show no windows and leave your own dock's settings alone. GitHub runs them on every pull request and also builds the app. The ones that click, drag or open a preview need a window on the screen, so they run only there.

Changes reach `develop` only through pull requests. Every pull request also has to raise the version in `Info.plist`, or its check fails. Versions have three numbers and follow [semantic versioning](https://semver.org): raise the middle one for a new feature (0.7.0 to 0.8.0), and the last one for a fix or other small change (0.7.0 to 0.7.1). Run `./check-version.sh` to see whether yours does.

## Signing

macOS normally treats every new build as a different app, so any permission you gave Moor stops working after a rebuild. To keep them, run this once and then build again:

    ./setup-signing.sh

It makes a certificate in a small keychain of its own, in `~/Library/Application Support/Moor/signing`, and `build.sh` uses it from then on. It asks for no password and leaves your login keychain alone. The first build signed this way needs its permissions once more, and later ones keep them.

Keep that folder private, because an app signed with its key can use the permissions you gave Moor. Deleting the folder undoes the setup. Moor builds without it too.

If permissions are on in System Settings but do not work, see [Permissions that stop working](GUIDE.md#permissions-that-stop-working).

## Releasing a version

Homebrew and the download link both give people the latest release, not what is on `develop`.

1. In the last pull request before the release, raise the version in `Info.plist` and set the same one in `Formula/moor.rb`, as `tag: "v0.7.0"`.
2. Merge it and [make the installer](#making-the-installer) from that commit.
3. Publish a GitHub release from the same commit, with that tag and `Moor.dmg` attached. Do this right after merging, because Homebrew cannot install Moor until the tag exists.

## Making the installer

    ./make-installer.sh

This makes `build/Moor.dmg`, for Apple silicon and Intel Macs. Attach it to a GitHub release under that exact name, because the download link in [Using Moor](GUIDE.md#install) always points to `Moor.dmg` in the latest release.

Make every released installer on a Mac with the same [signing](#signing) certificate. macOS then sees each version as the same app and people keep their permissions when they update. Keep a private backup of the signing folder, because a new certificate makes everyone allow Moor again. Anyone who gets the key could make an app that uses the permissions people gave Moor, so never put it in this repository or on GitHub.
