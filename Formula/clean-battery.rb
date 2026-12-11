# CleanBattery — Homebrew Formula (template, nice-to-have only)
#
# The primary delivery is the GitHub Actions-built .app zip (see
# README). This formula is a simple alternative for later: it builds
# from source with xcodebuild and does NOT download any prebuilt binary.
# The only runtime dependency is Homebrew's libimobiledevice.
#
# BEFORE USING: push this source to your own GitHub repo, create a
# release tarball, and replace the placeholder URL / SHA256 below with
# the real tarball URL and hash. Until then it will not install — use
# ./install.sh or the GitHub Actions artifact instead.

class CleanBattery < Formula
  desc "Menu-bar app showing battery for your Mac, iPhone/iPad and Bluetooth accessories — local only, no network"
  homepage "https://github.com/REPLACE-WITH-YOUR-USERNAME/clean-battery"
  # TODO: replace with a real release tarball after pushing to GitHub.
  url "https://github.com/REPLACE-WITH-YOUR-USERNAME/clean-battery/archive/refs/tags/v0.1.0.tar.gz"
  sha256 "REPLACE-WITH-SHA256-OF-THE-RELEASE-TARBALL"
  license "MIT"
  head "https://github.com/REPLACE-WITH-YOUR-USERNAME/clean-battery.git", branch: "main"

  depends_on xcode: ["15.0", :build]
  depends_on "libimobiledevice"

  def install
    # Build the app target only; the widget is embedded by Xcode.
    # -target, not -scheme: the repo has no shared scheme file.
    # CODE_SIGN_IDENTITY=- ad-hoc signs; a sandboxed app must be signed
    # to launch, so do NOT add CODE_SIGNING_ALLOWED=NO.
    system "xcodebuild", "-project", "CleanBattery.xcodeproj",
           "-target", "CleanBattery",
           "-configuration", "Release",
           "-derivedDataPath", "build",
           "CODE_SIGN_IDENTITY=-"
    prefix.install "build/Build/Products/Release/CleanBattery.app"
  end

  def caveats
    <<~EOS
      CleanBattery is installed at:
        #{prefix}/CleanBattery.app
      Copy it to /Applications if you want it there:
        cp -R #{prefix}/CleanBattery.app /Applications/

      It is signed ad-hoc by this formula (CODE_SIGN_IDENTITY=-).
      For a Developer ID build you can distribute / trust long-term,
      build from Xcode with your own team instead — see README.md
      "Codesign / notarization".

      iPhone/iPad reading needs Homebrew libimobiledevice (installed
      as a dependency above) and a cable-pair + Trust This Computer.
      In the sandboxed build, iPhone reading may show as unavailable;
      see README.md "iPhone / iPad" for why, and the Xcode unsandboxed
      local-build option.
    EOS
  end

  test do
    assert_predicate prefix/"CleanBattery.app", :exist?
    # No network test: the app must not make network requests.
    # The binary check is done by scripts/verify-no-binaries.sh in the repo.
  end
end
