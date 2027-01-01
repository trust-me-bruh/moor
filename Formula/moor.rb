# Lets Homebrew build and install Moor. This repository is its own tap; see README.md and GUIDE.md.
class Moor < Formula
  desc "Small second dock that sits next to Apple's Dock"
  homepage "https://github.com/trust-me-bruh/moor"
  # The latest release. Its version comes from the tag.
  url "https://github.com/trust-me-bruh/moor.git", tag: "v0.12.3"
  license "MIT"
  head "https://github.com/trust-me-bruh/moor.git", branch: "develop"

  depends_on macos: :ventura

  def install
    system "./build.sh"
    prefix.install "build/Moor.app"
  end

  def caveats
    <<~EOS
      Open Moor with:
        open #{opt_prefix}/Moor.app

      After an upgrade, choose Restart Moor from its menu to use the new version.

      If you use window previews or today's events, macOS forgets their permissions on every upgrade.
      Clear the old ones, then allow Moor again when it asks:
        tccutil reset ScreenCapture io.github.jimmy1977.moor
        tccutil reset Accessibility io.github.jimmy1977.moor
        tccutil reset Calendar io.github.jimmy1977.moor
    EOS
  end

  test do
    system "/usr/bin/codesign", "--verify", "--strict", prefix/"Moor.app"
  end
end
