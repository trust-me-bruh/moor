# Moor

Moor is a small second dock for macOS, written in Swift. See the [list of features](https://trust-me-bruh.github.io/moor/#features) on its web page, or [Using Moor](GUIDE.md) to install it and for the details.

## Get started

You need macOS 13 or later and Apple's Command Line Tools (`xcode-select --install`) or Xcode.

    git clone https://github.com/trust-me-bruh/moor.git
    cd moor
    ./build.sh
    open build/Moor.app

Run the tests with `./test.sh`. The code is in `Sources` and the tests are in `Tests`.

## Make a change

1. Start a branch from `develop`.
2. Add tests for any new feature.
3. Raise the version in `Info.plist`: 0.7.0 to 0.8.0 for a feature, or to 0.7.1 for a fix.
4. Open a pull request into `develop`. It can be merged once its checks pass.

[Working on Moor](CONTRIBUTING.md) has the details, and covers signing and releases.

[MIT license](LICENSE)
