# SECURITY.md — CleanBattery

Private, single-user, Mac-only app. It reads battery levels from your
own devices, displays them, and sends nothing anywhere. No account, no
server, no bundled third-party binary. The whole codebase is small
enough to read before you install it — that is the point.

## What data is read, and where it goes

| Data | Source | Destination |
|---|---|---|
| Mac battery % / charging | IOKit `IOPowerSources` | Displayed only |
| Magic accessory battery | IORegistry HID services (`BatteryPercent`) | Displayed only |
| AirPods / Bluetooth battery | `system_profiler SPBluetoothDataType -json` | Displayed only |
| iPhone/iPad UDID, name, battery % / charging | Homebrew `ideviceinfo` stdout, parsed as text | Displayed only |
| Apple Watch | Nothing read — no verifiable source | Displayed as unavailable |

Nowhere: no data is written to disk (beyond the app's own sandbox
container, which stores no battery history), no data is sent over the
network, no log file contains device data. UDIDs are truncated to
8 characters in the display name.

## Entitlements — each one, justified

App (`CleanBattery/CleanBattery.entitlements`) and widget
(`CleanBatteryWidget/CleanBatteryWidget.entitlements`):

- `com.apple.security.app-sandbox = true` — confines the app to its
  container; it cannot read your files, passwords, or other apps' data.
- `com.apple.security.device.bluetooth = true` — paired Bluetooth
  accessories.

Deliberately absent: any network entitlement, any file-access
entitlement, and any `temporary-exception` entitlement (in particular
no exception to exec Homebrew tools from the sandbox — see below).
Hardened runtime is on in the Xcode project.

## Trust boundary: Homebrew libimobiledevice

The one external dependency is Homebrew's `libimobiledevice`
(`idevice_id`, `ideviceinfo`). The app runs those two binaries only,
at fixed paths (`/opt/homebrew/bin` or `/usr/local/bin`), with
arguments as an argv array (no shell), a 5-second timeout, stderr
discarded, and only `BatteryCurrentCapacity` / `BatteryIsCharging`
(plus `DeviceName` / `ProductType` / `DeviceClass` for the name)
parsed as strict text. Any other output is ignored. If you do not
trust Homebrew either, do not install it — the app still works for
Mac + Magic, and iPhone shows unavailable. Nothing in the app will
download or install it for you.

## What is not in this app

No auto-updater, no network code, no telemetry / analytics / crash
reporting, no LAN sharing, no iCloud sync, no companion iPhone app,
no helper tool, no admin-password prompt, no background daemon, no
login item, no Keychain access, no private APIs. See `REFERENCE.md`
for the full list of AirBattery pieces that were left out and why
(including the `comptest` Watch binary, `logReader.sh` / `hidpp`,
Sparkle, and BLE packet reverse-engineering).

## Known trade-off: sandbox vs iPhone / AirPods

A sandboxed app cannot reliably exec a binary in `/opt/homebrew/bin`
or `/usr/sbin/system_profiler`. In the sandboxed cloud build, iPhone
and AirPods rows may therefore show as unavailable, while Mac and
Magic rows work (direct IOKit reads). That is the safe failure mode.

If you want those rows, the options are:
1. Accept Mac + Magic only in the sandboxed build.
2. Build from Xcode with sandboxing off, for your own local use only.
   Still no network, still no bundled binaries, still the same
   auditable source — but the app then runs with your full user
   privileges, so read the code first (checklist below) and do not
   distribute that build.
3. (Future) A signed XPC helper that runs `ideviceinfo` in its own
   sandbox. Not built here.

## Audit checklist — verify before installing

On your Mac, from the repo root:

```sh
# 1. No opaque binaries, no network code in Swift sources
./scripts/verify-no-binaries.sh
find . -name '*.dylib' -o -name '*.a' -o -name '*.framework' -o -name '*.xcframework'
# expected: no output

# 2. Read the providers (each file is short, data source in its header)
#    CleanBattery/MacBatteryProvider.swift
#    CleanBattery/MagicAccessoryProvider.swift
#    CleanBattery/AirPodsProvider.swift
#    CleanBattery/IOSDeviceProvider.swift

# 3. Read the entitlements — two keys each, both justified above
cat CleanBattery/CleanBattery.entitlements

# 4. Build from source yourself (never install a .app someone else built)
#    — via GitHub Actions (see README), or:
xcodebuild -project CleanBattery.xcodeproj -scheme CleanBattery \
  -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=NO

# 5. Verify the built app
codesign --verify --verbose build/Build/Products/Release/CleanBattery.app
codesign -d --entitlements - build/Build/Products/Release/CleanBattery.app
find build/Build/Products/Release/CleanBattery.app -name '*.dylib' -o -name '*.a'
# expected: no third-party dylibs; only the entitlements listed above

# 6. Behaviour check: Mac % must match System Settings > Battery;
#    iPhone % must match ideviceinfo output; Watch must show unavailable.
```

If any check fails, stop and fix it with a public API only — do not
work around it with a private API or a downloaded binary.
