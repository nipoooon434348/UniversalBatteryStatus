# REFERENCE.md — what was taken from AirBattery, and what was left out

CleanBattery was written from scratch, but its feature list was checked
against AirBattery (lihaoyun6/AirBattery, v1.6.3) by reading that repo's
source text only. No code was copied, no file was imported, and no
prebuilt binary from it is bundled. This note records, for each
AirBattery piece, whether it was replicated in clean form, reimplemented
simply, or left out — and why.

## Replicated in our own clean code

| AirBattery piece | CleanBattery equivalent | Notes |
|---|---|---|
| Internal battery via `IOPSCopyPowerSourcesInfo` + `AppleSmartBattery` IORegistry (`CurrentCapacity`, `MaxCapacity`, `IsCharging`, …) | `CleanBattery/MacBatteryProvider.swift` — IOPowerSources only | Same public API. We read only the percentage/charging keys; cycle count / health via the registry is a possible later addition, not needed for the menu bar. |
| iPhone/iPad via bundled `idevice_id -l` / `-n` and `ideviceinfo` (full info, then `-q com.apple.mobile.battery`) | `CleanBattery/IOSDeviceProvider.swift` — same commands, run against Homebrew's libimobiledevice at fixed paths | Same commands, different binary source (Homebrew, built from source). Added: argv array (no shell), 5s timeout, strict integer parsing, UDID deduplication. |
| Magic Mouse/Keyboard/Trackpad via IORegistry matching `AppleDeviceManagementHIDEventService`, `AppleBluetoothHIDKeyboard`, `BNBTrackpadDevice`, `BNBMouseDevice`, reading `BatteryPercent`, `BatteryStatusFlags`, `DeviceAddress`, `Product` | `CleanBattery/MagicAccessoryProvider.swift` | Same service classes and properties, own code. Safety change: no force-unwraps (`as!`) — a missing property reports the device as unavailable instead of crashing. |
| AirPods / other Bluetooth battery via `system_profiler SPBluetoothDataType -json`, keys `device_batteryLevelCase` / `Left` / `Right` / `Main` | `CleanBattery/AirPodsProvider.swift` | Same system tool and keys, own parser. Left+Right merged when within 3%, same as the reference. |
| Apple Watch via bundled `comptest` binary | `Helpers/watchbattery.c` + `CleanBattery/IOSDeviceProvider.swift` (WatchProvider) — our own C helper using libimobiledevice's public companion_proxy API, following the mechanism of nikias' public comptest gist | v2. Same mechanism, different code: compiled from source during the build, bundled in the app's Resources. No prebuilt binary. iPhone must be reachable over USB/Wi-Fi (Bluetooth-only cannot relay Watch battery). |
| Menu-bar app: status item + popover device list, ~1-minute refresh | `CleanBattery/CleanBatteryApp.swift` — `MenuBarExtra` + 60s timer | Same UX, simpler SwiftUI implementation. No Dock icon, no settings window in v0.1. |
| Widget showing the device list | `CleanBatteryWidget/CleanBatteryWidget.swift` | Same idea, simpler: the widget re-reads the local providers itself instead of reading a JSON file the app writes (the reference wrote `data.json` into the widget container). iPhone rows are unavailable in the widget by design. |

## Left out — and why

| AirBattery piece | Why it is NOT in CleanBattery |
|---|---|
| Bundled `libimobiledevice` binaries / `.dylib`s in the .app | The original caveat. Replaced by Homebrew libimobiledevice at runtime; repo ships no binaries. |
| Bundled `wificonnection` binary | Wi-Fi devices are found with `idevice_id -n` (part of Homebrew libimobiledevice). No extra binary needed. |
| Bundled `idevicesyslog` / Apple Pencil via device logs | Reads device logs; not needed for battery. Left out. |
| `logReader.sh` via `/bin/bash` + `hidpp` binary (Bluetooth HID log scanning) | A bundled shell script parsing system logs, plus another prebuilt binary. Not verifiable here; the IORegistry path covers Magic devices. |
| BLE advertisement parsing for AirPods (reverse-engineered open/close packet layout) | Undocumented packet format; fragile and needs a continuous BLE scan. `system_profiler` covers AirPods instead. |
| IOBluetooth KVC reads (`value(forKey: "batteryPercentSingle")`, `"isAppleDevice"`) | Private keys reached via key-value coding, not a public API. Left out. |
| Sparkle auto-updater + `appcast.xml` | No updater in this app. Updates = pull source, read the diff, rebuild (via GitHub Actions). |
| Nearcast / Multipeer LAN sharing | Not in this app. Single-user, single Mac. |
| Helper app / login item (`SMAppService`, `AirBatteryHelper`) | Not needed for a menu-bar app you launch yourself. No helper, no admin prompt. |
| Notifications / low-battery alerts, hide-device / blocklist settings, Dock mode, pinned status items | Settings and alerts from the reference; not needed for a minimal private build. The menu bar shows every device it can read. |

## What to re-check on the Mac

- `IOBluetoothDevice.batteryLevel` was considered and rejected — the
  IORegistry + system_profiler paths above are the ones AirBattery
  actually relied on for Magic / AirPods, and they are the ones
  implemented here.
- If `system_profiler` output changes format in a future macOS, the
  AirPods provider will fail safe to unavailable; the Mac and Magic
  rows are unaffected.
- If a future macOS documents a public API for Watch battery, add it
  as a new provider file and update SECURITY.md — do not add a binary.
