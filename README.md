# CleanBattery

A private, single-user macOS menu-bar app + WidgetKit widget that shows
battery levels for your Apple devices on your Mac. Local only.

> **Mac only. There is no iPhone app and no iOS target in this project.**
> "iPhone" below always means the Mac app reading a connected iPhone/iPad
> over USB or Wi-Fi sync — the same way AirBattery did.
>
> **Status: v1 built and running.** The GitHub Actions workflow went
> green on run #5 (2026-12-11) and the app runs on the user's Mac:
> Mac battery and Magic Mouse rows work. v2 (this source) makes the
> app unsandboxed and adds Apple Watch battery via a helper built
> from source — see "What it does" and `SECURITY.md`. v2 has not been
> built yet; the next workflow run is its first build. Do not treat
> v2 as a tested Mac binary until that run goes green.

## What it does

| Device | How the Mac app reads it | Expected result |
|---|---|---|
| This Mac | IOKit `IOPowerSources` | Reliable % + charging |
| iPhone / iPad | Homebrew `libimobiledevice` CLI (`idevice_id`, `ideviceinfo`), run by the Mac app — **not bundled** | Works when paired/trusted; see below |
| Magic Mouse / Keyboard / Trackpad | IORegistry HID services (`BatteryPercent`) | Reliable when the accessory reports it |
| AirPods (Case / Left / Right) | `system_profiler SPBluetoothDataType -json` | Works when macOS reports it |
| Other Bluetooth devices | `system_profiler` (`device_batteryLevelMain`) | Works when macOS reports it |
| Apple Watch Series 10 | Bundled `watchbattery` helper (`Helpers/watchbattery.c`, compiled from source during the build), reading through the paired iPhone via libimobiledevice's companion_proxy | Works when the iPhone is reachable over USB or Wi-Fi sync |

The app never shows a fake number. Unknown = "—" with a reason.
See `REFERENCE.md` for what was taken from AirBattery and what was
left out. See `SECURITY.md` for why v2 is unsandboxed.

## Get the built app — GitHub Actions (the free cloud Mac)

This is the primary delivery path. You do the steps below once; the
cloud Mac does the building and testing, and you download a finished
`.app` zip. No credentials, certificates, or secrets are needed.

### Cost

GitHub Actions on standard runners is **free for public repositories**.
For a **private** repository, GitHub Free includes $12 of compute a
month, and a standard macOS minute costs $0.08 — about 150 macOS
minutes a month, roughly 15–25 builds of this app (a build takes
5–10 minutes). No payment is taken unless you raise the spend limit.
Source: GitHub Actions billing docs.

Recommendation: make the repo **public** if you are comfortable with
that — then builds are free and unlimited, and the source is auditable
by anyone. Private is fine too; just know the ~150-minute monthly
budget. Either way, this app contains nothing private — no keys,
no personal data, no credentials.

### Step-by-step

1. **Create the repo** on GitHub (github.com/new):
   - Name: `clean-battery` (any name works)
   - Visibility: Public (free builds) or Private (fine, see cost above)
   - Do NOT initialise with a README — push this source as-is.
   - Do NOT push to your KeyFlow repo (`absnaik810/keyflow`) — this is
     a different project.
2. **Push this source** from your Mac (or any machine with git):
   ```sh
   cd clean-battery
   git init
   git add .
   git commit -m "CleanBattery v0.1.0"
   git branch -M main
   git remote add origin https://github.com/<your-username>/clean-battery.git
   git push -u origin main
   ```
   Replace `<your-username>` with your GitHub username. No GitHub
   credentials are needed by, or stored in, this app.
3. **Watch the build:** on GitHub, open the repo → **Actions** tab →
   the "Build CleanBattery (macOS)" run. It checks out the source,
   runs the no-binaries check, installs Homebrew `libimobiledevice`,
   builds with `xcodebuild`, verifies the signature and entitlements,
   smoke-tests that the app launches and stays alive, zips the `.app`,
   and uploads it as an artifact. First run takes 5–10 minutes.
   You can also re-run it any time from Actions → Run workflow.
4. **Download the finished app:** when the run is green, open the run
   → **Artifacts** → `CleanBattery-macOS` → download the zip.
   Unzip it — it contains `CleanBattery.app`.
5. **Install:** drag `CleanBattery.app` to `/Applications`, then see
   "First launch" below.

If the workflow fails, the log will say which step failed (most likely
an Xcode / project-file issue — see "If the build fails"). Fix it in
source, push, and the workflow re-runs.

### What the cloud build produces

- `CleanBattery-macOS.zip` — one file, containing `CleanBattery.app`
  (menu-bar app, with the WidgetKit widget embedded in
  `Contents/PlugIns/CleanBatteryWidget.appex`).
- The app is **ad-hoc signed** (no Developer ID, not notarized).
  See "First launch" — Gatekeeper will warn once, and the fix is a
  right-click → Open, not disabling Gatekeeper.
- The workflow artifact is kept for 30 days. Download it within that
  window, or re-run the workflow to build a fresh one.

## First launch — exactly what you will see

1. **Gatekeeper warning** (because the app is ad-hoc signed, not
   notarized): macOS says CleanBattery "cannot be opened because the
   developer cannot be verified" (or similar). This is expected.
   Fix: in Finder, **right-click** `CleanBattery.app` → **Open** →
   click **Open** in the dialog. After that one time, it launches
   normally. Do NOT disable Gatekeeper globally, and do NOT use
   `spctl --master-disable`.
2. **A battery icon appears in the menu bar.** Click it to see the
   device list. There is no Dock icon and no main window — it is a
   menu-bar-only app.
3. **No Bluetooth permission prompt** is expected with the current
   providers (they use IORegistry and `system_profiler`, not a
   Bluetooth scan). If a future version adds a CoreBluetooth scan,
   macOS will prompt once and you can allow or deny it.
4. **No network prompt, no admin password prompt.** The app makes no
   network requests and never asks for your password. If anything
   asks for an admin password during install, stop — that is not
   this app.
5. **Widget (optional):** right-click the desktop / Notification
   Centre → Edit Widgets → add CleanBattery. It shows Mac + Magic +
   AirPods rows; iPhone rows say "Open the app" (the widget does not
   run the iPhone CLI — by design).

## iPhone / iPad — pairing (from the Mac app)

1. On your Mac, install the runtime dependency (Homebrew builds it
   from source):
   ```sh
   brew install libimobiledevice
   ```
2. Connect your iPhone/iPad by cable once, tap **Trust This Computer**
   on the phone, enter its passcode.
3. Check it works from Terminal before trusting the app:
   ```sh
   idevice_id -l
   ideviceinfo -u <UDID-from-above> -q com.apple.mobile.battery
   ```
   You should see `BatteryCurrentCapacity` and `BatteryIsCharging`.
   If that fails, the app will also fail — fix pairing first.
4. Wi-Fi sync: after the cable trust, iOS can also sync over Wi-Fi.
   The app lists those devices with `idevice_id -n`; it makes no
   network request of its own.

**Unsandboxed in v2 — read this:** v1 was sandboxed, and the sandbox
blocked the app from exec'ing `/usr/sbin/system_profiler` and the
Homebrew tools, so on the user's Mac the iPhone/iPad and AirPods rows
showed as unavailable even after `brew install libimobiledevice`.
v2 removes the sandbox (see `CleanBattery/CleanBattery.entitlements`
and `SECURITY.md`) so those subprocesses — and the bundled
watchbattery helper — can run. The trade-off is plain: the app runs
with your full user privileges. It still has no network code, no
telemetry, no file access beyond reading battery state, and hardened
runtime stays on — and it is still private, single-user, for your
own Mac only. Do not distribute this build.

## Apple Watch — pairing (through the iPhone)

The Watch is read through its paired iPhone, not directly:

1. Cable-pair the iPhone once and tap **Trust This Computer**
   (same step as iPhone/iPad above), and keep
   `brew install libimobiledevice` installed — the watchbattery
   helper needs its libraries at runtime too.
2. The iPhone must then be reachable over USB cable or Wi-Fi sync.
   An iPhone found only over Bluetooth cannot relay Watch battery.
3. Hit Refresh in the app. If no Watch is paired, or the iPhone is
   not reachable, the Watch row honestly shows unavailable.

## Build it yourself on your Mac (optional, not required)

If you would rather build locally than use GitHub Actions:

```sh
cd clean-battery
./scripts/verify-no-binaries.sh
./install.sh
```

`install.sh` runs the binary check, installs Homebrew
`libimobiledevice` if Homebrew is present, builds Release with
`xcodebuild`, verifies the signature, and copies the app to
`/Applications/CleanBattery.app`. Or open `CleanBattery.xcodeproj`
in Xcode, set your Development Team, and press Run — that is also
the path for a Developer ID-signed build (see below).

## Codesign / notarization

No certificate is included in this repo. For personal use:

- **Ad-hoc** (what the cloud build and `install.sh` do):
  `CODE_SIGN_IDENTITY=-`. Works on your Mac, Gatekeeper warns once
  (see "First launch").
- **Developer ID** (if you have a paid Apple Developer account,
  $99/yr): in Xcode set your Development Team, build Release, then
  notarize with `notarytool` and staple. That removes the Gatekeeper
  warning. Do not paste your Apple ID password or app-specific
  password into any file in this repo.

## Homebrew

A formula template is in `Formula/clean-battery.rb`. It is a
nice-to-have, not the delivery path: it builds from source with
`xcodebuild` and depends on `libimobiledevice`, and it will not work
until you push this source to a GitHub repo and replace the
placeholder repo URL / SHA256 with a real release tarball. Use the
GitHub Actions zip above unless you specifically want a `brew`
install.

## Verify before trusting it

```sh
./scripts/verify-no-binaries.sh
find . -name '*.dylib' -o -name '*.a' -o -name '*.framework' -o -name '*.xcframework'
# expected: no output from find, and the script prints OK
grep -RIn 'URLSession\|Sparkle' --include='*.swift' .
# expected: no output — there is no network code in the Swift sources
```

After building, check the built app the same way:

```sh
find /Applications/CleanBattery.app -name '*.dylib' -o -name '*.a'
codesign --verify --verbose /Applications/CleanBattery.app
codesign -d --entitlements - /Applications/CleanBattery.app
```

## If the build fails

Most likely causes, in order:

1. **Xcode project file issue** — the `.pbxproj` was written by hand
   on Linux and never opened in Xcode. Open it in Xcode on a Mac;
   Xcode will report the problem (usually a missing file reference
   or a build-phase mismatch). Fix it there, commit, push, re-run.
2. **API change** — `IOBluetoothDevice`, `system_profiler` JSON keys,
   or `MenuBarExtra` behaviour changed in the macOS/Xcode version on
   the runner. The fix is a public-API change only; do not work
   around it with a private API or a downloaded binary.
3. **Homebrew failure on the runner** — `brew install libimobiledevice`
   is a standard step; if it fails, re-run the workflow once before
   debugging further.

## Limitations — honest list

- **Apple Watch:** needs the paired iPhone reachable over USB or
  Wi-Fi sync (see above). Bluetooth-only iPhone discovery cannot
  relay Watch battery, and no Watch is shown if none is paired.
- **Widget:** Mac + Magic + AirPods only, refreshes at most every
  15 minutes (WidgetKit policy). Open the app for iPhone and Watch
  readings.
- **Untested:** v2 has never compiled. The GitHub Actions run is its
  first real build; the hand-written Xcode project file (plus the new
  shell-script build phase for the helper) is the most likely thing
  to need a fix.

## Files

- `CleanBattery/` — menu-bar app, providers, entitlements, Info.plist
- `Helpers/` — `watchbattery.c`, the Watch helper (built from source
  during the Xcode build, bundled in the app's Resources)
- `Shared/` — `BatteryModel.swift`, `BatteryStore.swift`
- `CleanBatteryWidget/` — WidgetKit extension
- `CleanBattery.xcodeproj/` — Xcode project (macOS 14+, Swift 5)
- `.github/workflows/build.yml` — cloud-Mac build (the delivery path)
- `Formula/clean-battery.rb` — Homebrew formula template
- `install.sh` — local build + install to /Applications
- `scripts/verify-no-binaries.sh` — binary / network-code check
- `REFERENCE.md` — what was taken from AirBattery, what was left out
- `SECURITY.md` — what it reads, entitlements, audit checklist
