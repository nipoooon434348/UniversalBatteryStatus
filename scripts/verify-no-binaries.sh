#!/bin/sh
# CleanBattery — scripts/verify-no-binaries.sh
# Fails if this repo contains any prebuilt binary, bundled library, or
# framework. Run it before every build and before pushing to GitHub.
# Also fails on network APIs / shell execution in Swift code.
# NOTE: // comments are stripped before the code checks, so that a
# comment saying "no telemetry" does not trip the telemetry check.
set -eu
cd "$(dirname "$0")/.."

echo "Checking for bundled binaries (.dylib, .a, .framework, .xcframework, .so, Mach-O executables)..."
FOUND="$(find . -path ./.git -prune -o -type f \( -name '*.dylib' -o -name '*.a' -o -name '*.framework' -o -name '*.xcframework' -o -name '*.so' \) -print || true)"
if [ -n "$FOUND" ]; then
  echo "FAIL: prebuilt binaries found:"
  echo "$FOUND"
  exit 1
fi
# Any file that is a Mach-O binary (not a text source file)?
MACHO="$(find . -path ./.git -prune -o -type f -print0 | xargs -0 file 2>/dev/null | grep -i 'Mach-O' || true)"
if [ -n "$MACHO" ]; then
  echo "FAIL: Mach-O binaries found:"
  echo "$MACHO"
  exit 1
fi

# Strip // comments from Swift sources into a temp dir for code checks.
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT INT TERM
mkdir -p "$TMPDIR/swift"
find . -path ./.git -prune -o -name '*.swift' -type f -print | while read -r f; do
  mkdir -p "$TMPDIR/swift/$(dirname "$f")"
  sed 's://.*::' "$f" > "$TMPDIR/swift/$f"
done

echo "Checking for network / telemetry APIs in Swift code (comments stripped)..."
NET="$(grep -RInE 'URLSession|NSURLConnection|Sparkle|SPUUpdater|telemetry|analytics' "$TMPDIR/swift" || true)"
if [ -n "$NET" ]; then
  echo "FAIL: network-related code found in Swift sources:"
  echo "$NET"
  exit 1
fi

echo "Checking for outbound web URLs in Swift code..."
# The only http(s) literal allowed anywhere is the Shortcut listener's
# LAN-only URL in CleanBattery/CleanBatteryApp.swift — it is built as
# "http://" + the Mac's Bonjour hostname + ":48151/battery", an mDNS
# local address, never an internet host. Everything else fails.
URLS="$(grep -RInE 'https?://' "$TMPDIR/swift" || true)"
BAD_URLS="$(echo "$URLS" | grep -v 'CleanBattery/CleanBatteryApp.swift' || true)"
if [ -n "$BAD_URLS" ]; then
  echo "FAIL: unexpected web URL in Swift sources:"
  echo "$BAD_URLS"
  exit 1
fi

echo "Checking for shell execution / dynamic loading in Swift code (comments stripped)..."
BAD="$(grep -RInE '"/bin/sh"|"/bin/bash"|system\(|popen|dlopen|dlsym' "$TMPDIR/swift" || true)"
if [ -n "$BAD" ]; then
  echo "FAIL: shell / dynamic-loading patterns found:"
  echo "$BAD"
  exit 1
fi

echo "Checking that only the approved subprocess paths appear in Swift code..."
# Allowed literal paths: the two Homebrew idevice locations and
# /usr/sbin/system_profiler. The generic run() helper takes `path` as a
# parameter (no literal), and its only call sites use those lists.
PATHS="$(grep -RInoE '"/(opt/homebrew|usr/local|usr/sbin)/[^"]*"' "$TMPDIR/swift" || true)"
echo "$PATHS"
BAD_PATHS="$(echo "$PATHS" | grep -vE '"/opt/homebrew/bin/idevice(_id|info)"|"/usr/local/bin/idevice(_id|info)"|"/usr/sbin/system_profiler"' || true)"
if [ -n "$BAD_PATHS" ]; then
  echo "FAIL: unexpected executable path in Swift sources:"
  echo "$BAD_PATHS"
  exit 1
fi

echo "OK: no prebuilt binaries, no network code, no shell execution in Swift sources."
echo "Files in repo: $(find . -path ./.git -prune -o -type f -print | wc -l | tr -d ' ')"
