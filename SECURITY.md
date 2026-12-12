# SECURITY.md — CleanBattery

Private, single-user, Mac-only app. It reads battery levels from your
own devices, displays them, and sends nothing anywhere. No account, no
server, no bundled third-party binary. The whole codebase is small
enough to read before you install it — that is the point. One inbound
exception: it can receive battery readings pushed by your iPhone
Shortcut over your home Wi-Fi (see "iPhone Shortcut listener" below).
That is inbound only and LAN-only — the app still makes no outbound
connection to anything.

## What data is read, and where it goes

| Data | Source | Destination |
|---|---|---|
| Mac battery % / charging | IOKit `IOPowerSources` | Displayed only |
| Magic accessory battery | IORegistry HID services (`BatteryPercent`) | Displayed only |
| AirPods / Bluetooth battery | `system_profiler SPBluetoothDataType -json` | Displayed only |
| iPhone/iPad UDID, name, battery % / charging | Homebrew `ideviceinfo` stdout, parsed as text | Displayed only |
| Apple Watch | Bundled `watchbattery` helper (built from source, see below) through the paired iPhone's companion_proxy | Displayed only |
| iPhone/iPad battery % (pushed) | iPhone Shortcut POST to the LAN listener (see "iPhone Shortcut listener" below) | Displayed only |

Nowhere: no data is written to disk, no data is sent over the
network, no log file contains device data. UDIDs are truncated to
8 characters in the display name. The one network flow is inbound
only: the Shortcut listener receives battery readings on the LAN and
never sends anything out.

## Entitlements — each one, justified

App (`CleanBattery/CleanBattery.entitlements`) and widget
(`CleanBatteryWidget/CleanBatteryWidget.entitlements`):

- `com.apple.security.app-sandbox = false` — v2 is UNSANDBOXED, by
  design, not by accident. v1 was sandboxed, and the sandbox blocked
  the app from exec'ing `system_profiler` and the Homebrew
  libimobiledevice tools, so AirPods and iPhone rows always showed
  unavailable even with libimobiledevice installed — and the bundled
  watchbattery helper could not run at all. Unsandboxed, those
  subprocesses run. The trade-off, stated plainly: the app now runs
  with your full user privileges, so read the code before installing.
  What does not change: no outbound network, no telemetry, no file access
  beyond reading battery state, no admin-password prompt, hardened
  runtime stays on, and the app is still only for your own Mac — do
  not distribute this build.
- `com.apple.security.device.bluetooth = true` — paired Bluetooth
  accessories.

Deliberately absent: any network entitlement and any file-access
entitlement. Hardened runtime is on in the Xcode project. (The app is
unsandboxed, so it needs no network entitlement to listen; the
Shortcut listener is LAN-only by code — private-IP check plus token —
not by entitlement. See below.)

## Trust boundary: Homebrew libimobiledevice + the watchbattery helper

The external dependency is Homebrew's `libimobiledevice`
(`idevice_id`, `ideviceinfo`). The app runs those two binaries only,
at fixed paths (`/opt/homebrew/bin` or `/usr/local/bin`), with
arguments as an argv array (no shell), a 5-second timeout, stderr
discarded, and only `BatteryCurrentCapacity` / `BatteryIsCharging`
(plus `DeviceName` / `ProductType` / `DeviceClass` for the name)
parsed as strict text. Any other output is ignored. If you do not
trust Homebrew either, do not install it — the app still works for
Mac + Magic, and iPhone shows unavailable. Nothing in the app will
download or install it for you.

The Watch helper, `watchbattery`, is our own C program in
`Helpers/watchbattery.c`, written against libimobiledevice's public
`companion_proxy` API (following the mechanism of nikias' public
comptest gist — see that file's header). It is compiled from source
on every build by the "Build watchbattery helper" shell-script phase
in the Xcode project, using the Homebrew libimobiledevice installed
on the build machine, and placed in the app bundle's
`Contents/Resources/watchbattery`. The Swift app runs it with the
iPhone UDID as its only argument (argv array, no shell), a
20-second timeout, and parses only `BatteryCurrentCapacity`,
`BatteryIsCharging`, and `ProductType` from its stdout. It never
requests or prints serial numbers. At runtime it needs the Homebrew
libimobiledevice dylibs present on the Mac — the same
`brew install libimobiledevice` the iPhone rows already need. No
prebuilt binary is shipped anywhere: the helper exists only as
source in the repo and as a freshly compiled binary inside the
built .app (check with `./scripts/verify-no-binaries.sh` — it scans
the repo, which contains text source only).

## iPhone Shortcut listener (LAN-only, inbound only)

The iPhone only answers battery queries while charging or awake, so the
app also accepts readings the iPhone pushes itself, via the Shortcuts
app (see `SHORTCUT.md` for setup). The listener
(`ShortcutListener` in `CleanBattery/CleanBatteryApp.swift`):

- Listens on TCP port **48151**, fixed. One route only: `POST /battery`
  with a JSON body `{"token", "kind", "name", "level", "charging?"}`.
- Accepts a connection only from a private LAN address (10/8,
  172.16/12, 192.168/16), IPv6 link-local / unique-local, or loopback.
  Anything else is dropped before any data is read.
- Requires the **token** shown in the menu (tap "Copy token"). The token
  is 32 random hex characters, generated once on first launch, stored
  in UserDefaults on this Mac only. A wrong or missing token gets a 403
  and the post is ignored. The token never leaves the Mac except when
  you paste it into the Shortcut yourself.
- Parses only `level` (0–100, strict) and the optional `charging` flag
  from the JSON. Any other field is ignored. No other route, no file
  access, no shell, no outbound request of any kind.
- Runs only in the main app, never in the widget. If the port is taken,
  it logs the failure and the app keeps working on polling alone.

## What is not in this app

No auto-updater, no outbound network, no telemetry / analytics / crash
reporting, no LAN sharing, no iCloud sync, no companion iPhone app,
no admin-password prompt, no background daemon, no login item, no
Keychain access, no private APIs. The only helper is `watchbattery`,
built from source in this repo (see above) — no helper asking for an
admin password, no privileged helper. See `REFERENCE.md`
for the full list of AirBattery pieces that were left out and why
(including the `comptest` Watch binary — v2 replicates its mechanism
in clean form instead of bundling it — `logReader.sh` / `hidpp`,
Sparkle, and BLE packet reverse-engineering).

## Known trade-off: unsandboxed in v2 (was: sandbox vs iPhone / AirPods)

v1 was sandboxed, and that is exactly why iPhone and AirPods rows
showed as unavailable on the user's Mac even after
`brew install libimobiledevice`: a sandboxed app cannot reliably exec
a binary in `/opt/homebrew/bin` or `/usr/sbin/system_profiler`. v2
removes the sandbox (see Entitlements above) so those subprocesses —
and the bundled watchbattery helper — can run. The cost is the
sandbox's confinement: the app runs with your full user privileges.
That is acceptable here only because the app is private, single-user,
makes no outbound network connection, reads nothing but battery state, and is
small enough to audit (checklist below). If you would rather have
sandboxing back, the only honest option is Mac + Magic rows only.

Watch note: the Watch is read through its paired iPhone, which must
be reachable over USB cable or Wi-Fi sync (cable-pair once and tap
Trust This Computer). An iPhone found only over Bluetooth cannot
relay Watch battery — that is a limitation of the companion_proxy
path, not of this app.

## Audit checklist — verify before installing

On your Mac, from the repo root:

```sh
# 1. No opaque binaries; the only network code is the LAN-only
#    Shortcut listener (see SECURITY.md) — verify-no-binaries.sh
#    enforces this (no URLSession, no outbound URLs)
./scripts/verify-no-binaries.sh
find . -name '*.dylib' -o -name '*.a' -o -name '*.framework' -o -name '*.xcframework'
# expected: no output

# 2. Read the providers (each file is short, data source in its header)
#    CleanBattery/MacBatteryProvider.swift
#    CleanBattery/MagicAccessoryProvider.swift
#    CleanBattery/AirPodsProvider.swift
#    CleanBattery/IOSDeviceProvider.swift

# 3. Read the entitlements — sandbox is OFF in v2 (see above), one
#    Bluetooth key each, both justified above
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
#    iPhone % must match ideviceinfo output; Watch % must match the
#    Watch itself when the iPhone is reachable over USB/Wi-Fi — and
#    must show unavailable (never a number) when it is not.
```

If any check fails, stop and fix it with a public API only — do not
work around it with a private API or a downloaded binary.
