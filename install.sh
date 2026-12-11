#!/bin/sh
# CleanBattery — install.sh
# Builds CleanBattery from source on your Mac and copies it to /Applications.
# No download of any prebuilt app binary. Requires Xcode + Command Line Tools.
# Usage:
#   ./install.sh            # Release build, ad-hoc sign, copy to /Applications
#   ./install.sh --no-copy  # build only, leave the .app in build/
set -eu

cd "$(dirname "$0")"

echo "== CleanBattery: checking prerequisites =="
command -v xcodebuild >/dev/null || { echo "xcodebuild not found — install Xcode from the App Store first."; exit 1; }

echo "== Verifying no prebuilt binaries in this repo =="
./scripts/verify-no-binaries.sh

echo "== Installing Homebrew libimobiledevice (built from source by Homebrew) =="
if command -v brew >/dev/null; then
  brew install libimobiledevice || true
else
  echo "Homebrew not found — install it from https://brew.sh, then run: brew install libimobiledevice"
  echo "Continuing without iPhone/iPad support; Mac + Bluetooth will still work."
fi

echo "== Building with xcodebuild (Release) =="
# -target, not -scheme: this repo has no shared scheme file, so -scheme
# fails on a fresh checkout. CODE_SIGN_IDENTITY=- ad-hoc signs the app;
# do NOT add CODE_SIGNING_ALLOWED=NO — a sandboxed app must be signed
# to launch at all, and an unsigned build would fail to run.
xcodebuild -project CleanBattery.xcodeproj \
  -target CleanBattery \
  -configuration Release \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY=-

APP="build/Build/Products/Release/CleanBattery.app"
if [ ! -d "$APP" ]; then
  echo "Build did not produce $APP — check the xcodebuild output above."
  exit 1
fi

echo "== Verifying the built app =="
codesign --verify --verbose "$APP" || echo "(ad-hoc signature verification — see README for Developer ID signing)"
echo "Bundled dylibs in the built app (should be none from third parties):"
find "$APP" -name "*.dylib" -o -name "*.a" | head -20 || true

if [ "${1:-}" != "--no-copy" ]; then
  echo "== Copying to /Applications/CleanBattery.app =="
  rm -rf /Applications/CleanBattery.app
  cp -R "$APP" /Applications/CleanBattery.app
  echo "Installed. Open /Applications/CleanBattery.app (right-click > Open on first launch if Gatekeeper asks)."
else
  echo "Built only: $APP"
fi
echo "Done."
