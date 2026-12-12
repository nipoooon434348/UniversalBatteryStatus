// CleanBattery — CleanBattery/AirPodsProvider.swift
// DATA SOURCE: /usr/sbin/system_profiler SPBluetoothDataType -json
// — Apple's own system tool, invoked as a subprocess with an argv array
// (no shell), output parsed as JSON. Read-only, local only, no network.
//
// What this replicates, in our own code, from the AirBattery reference:
// AirPods (Case / Left / Right) and other Bluetooth devices' battery
// levels are reported by macOS in the Bluetooth section of
// system_profiler, as device_batteryLevelCase / device_batteryLevelLeft /
// device_batteryLevelRight / device_batteryLevelMain, e.g. "85%".
// We parse exactly those keys from the JSON, for connected devices only.
//
// What we deliberately do NOT replicate:
//   - AirBattery's BLE advertisement parsing (CoreBluetooth manufacturer
//     data, reverse-engineered AirPods open/close packet layout). It is
//     fragile, undocumented, and a continuous BLE scan drains battery.
//   - AirBattery's IOBluetooth KVC reads (value(forKey:
//     "batteryPercentSingle") / "isAppleDevice"). Those are private keys
//     reached via key-value coding, not a public API.
//   - Any bundled binary. system_profiler ships with macOS.
//
// SANDBOX NOTE (v2): the app is no longer sandboxed — v1's sandbox
// blocked exec of /usr/sbin/system_profiler, so this provider always
// failed safe to "unavailable". Unsandboxed, the subprocess runs and
// AirPods rows work. See SECURITY.md for the trade-off. The failure is
// still silent and per-device: Mac and Magic rows are unaffected.

import Foundation

public struct AirPodsProvider {
    public init() {}

    /// Run system_profiler with an argv array (no shell), 10s timeout.
    private func runSystemProfiler() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
            if process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    private func percent(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let cleaned = raw.replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard let value = Int(cleaned), (0...100).contains(value) else { return nil }
        return value
    }

    public func read() async -> [DeviceBattery] {
        guard let output = runSystemProfiler(),
              let data = output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = json["SPBluetoothDataType"] as? [[String: Any]],
              let section = sections.first,
              let connected = section["device_connected"] as? [[String: Any]]
        else {
            return [DeviceBattery(
                id: "airpods-unavailable", name: "AirPods / Bluetooth", kind: .airPods,
                level: nil, isCharging: nil, source: "system_profiler SPBluetoothDataType",
                detail: "Bluetooth battery data unavailable (system_profiler could not run or reported no battery data).")]
        }

        var rows: [DeviceBattery] = []
        for entry in connected {
            guard let name = entry.keys.first,
                  let info = entry[name] as? [String: Any] else { continue }
            let address = info["device_address"] as? String ?? name
            let isApple = (info["device_vendorID"] as? String) == "0x004C"

            // AirPods: Case / Left / Right. Merge Left+Right into one row
            // when they are within 3% of each other (reference behaviour),
            // otherwise list them separately.
            let caseLevel = percent(info["device_batteryLevelCase"] as? String)
            let leftLevel = percent(info["device_batteryLevelLeft"] as? String)
            let rightLevel = percent(info["device_batteryLevelRight"] as? String)
            if caseLevel != nil || leftLevel != nil || rightLevel != nil {
                if let c = caseLevel {
                    rows.append(DeviceBattery(
                        id: "ap-case-\(address)", name: "\(name) (Case)", kind: .airPods,
                        level: c, isCharging: nil, source: "system_profiler SPBluetoothDataType"))
                }
                if let l = leftLevel, let r = rightLevel, abs(l - r) < 3 {
                    rows.append(DeviceBattery(
                        id: "ap-both-\(address)", name: name, kind: .airPods,
                        level: min(l, r), isCharging: nil, source: "system_profiler SPBluetoothDataType"))
                } else {
                    if let l = leftLevel {
                        rows.append(DeviceBattery(
                            id: "ap-left-\(address)", name: "\(name) (Left)", kind: .airPods,
                            level: l, isCharging: nil, source: "system_profiler SPBluetoothDataType"))
                    }
                    if let r = rightLevel {
                        rows.append(DeviceBattery(
                            id: "ap-right-\(address)", name: "\(name) (Right)", kind: .airPods,
                            level: r, isCharging: nil, source: "system_profiler SPBluetoothDataType"))
                    }
                }
                continue
            }

            // Other Bluetooth devices: batteryLevelMain, excluding Apple
            // devices (those are covered by the Magic / AirPods paths).
            if !isApple, let main = percent(info["device_batteryLevelMain"] as? String) {
                rows.append(DeviceBattery(
                    id: "bt-\(address)", name: name, kind: .otherBluetooth,
                    level: main, isCharging: nil, source: "system_profiler SPBluetoothDataType"))
            }
        }
        // system_profiler can list the same AirPods twice (e.g. one entry
        // with Case+Left+Right, another with Case only). Drop exact
        // duplicate rows (same name + level) so the Case never shows twice.
        var seen = Set<String>()
        return rows.filter { seen.insert("\($0.name)|\($0.level ?? -1)|\($0.kind)").inserted }
    }
}
