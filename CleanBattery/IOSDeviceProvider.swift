// CleanBattery — CleanBattery/IOSDeviceProvider.swift
// DATA SOURCE: iPhone / iPad battery, read FROM the Mac app.
// There is NO iOS app and NO iOS target in this project — the Mac app
// reads a connected iPhone/iPad over USB or Wi-Fi sync, the same way
// AirBattery did, but without any bundled binary.
//
// What this replicates, in our own code, from the AirBattery reference:
//   idevice_id -l            -> UDIDs of USB-connected devices
//   idevice_id -n            -> UDIDs of network (Wi-Fi sync) devices
//   ideviceinfo -u <UDID>    -> DeviceName, ProductType, DeviceClass
//   ideviceinfo -u <UDID> -q com.apple.mobile.battery
//                            -> BatteryCurrentCapacity, BatteryIsCharging
// AirBattery ran those same tools from binaries bundled in its .app.
// We run them from Homebrew instead (see below) and parse only the
// keys listed above, as plain text, with strict integer checks.
//
// What we deliberately do NOT replicate:
//   - The bundled libimobiledevice binaries / .dylibs. This repo ships none.
//   - The bundled `wificonnection` binary. Wi-Fi devices are found with
//     `idevice_id -n`, which is part of Homebrew libimobiledevice.
//   - The bundled `comptest` binary for Apple Watch. Instead, v2 ships
//     our own helper, Helpers/watchbattery.c, written from scratch
//     against libimobiledevice's public companion_proxy API (following
//     the mechanism of nikias' public comptest gist — see that file's
//     header). It is compiled from source during the Xcode build and
//     bundled in the app's Contents/Resources; no prebuilt binary.
//   - The bundled `idevicesyslog` / Apple Pencil path. Not needed for
//     battery, and it reads device logs.
//
// TRUST BOUNDARY: the app looks for Homebrew's libimobiledevice only,
// at /opt/homebrew/bin (Apple Silicon) or /usr/local/bin (Intel).
// Homebrew builds those tools from source. Arguments are passed as an
// argv array (no shell), UDIDs come from idevice_id itself, output is
// parsed as text only, stderr is discarded, each call times out after
// 5 seconds. If the tools are missing, untrusted, or the call fails,
// the device is reported as unavailable.
//
// SANDBOX NOTE (v2): the app is no longer sandboxed — v1's sandbox
// blocked exec of the Homebrew tools (and even stat'ing their paths),
// so iPhone rows showed "not installed" even with libimobiledevice
// installed. Unsandboxed, the subprocesses run. See SECURITY.md for
// the trade-off. The failure mode is still fail-safe to "unavailable".

import Foundation

public struct IOSDeviceProvider {
    public init() {}

    /// Homebrew install locations only. Never search $PATH, never run a
    /// binary found in a user-writable or downloaded location.
    private static let ideviceIDPaths = [
        "/opt/homebrew/bin/idevice_id",
        "/usr/local/bin/idevice_id",
    ]
    private static let ideviceInfoPaths = [
        "/opt/homebrew/bin/ideviceinfo",
        "/usr/local/bin/ideviceinfo",
    ]

    private static func firstExisting(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Run a binary with an argv array (no shell), capture stdout, enforce timeout.
    static func run(_ path: String, args: [String], timeoutSeconds: TimeInterval = 5) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) {
            if process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    /// "Key: value" line lookup. Returns the raw value, or nil.
    static func stringValue(from output: String, key: String) -> String? {
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0] == key else { continue }
            return parts[1]
        }
        return nil
    }

    static func intValue(from output: String, key: String, range: ClosedRange<Int>) -> Int? {
        guard let raw = stringValue(from: output, key: key),
              let value = Int(raw), range.contains(value) else { return nil }
        return value
    }

    /// UDIDs of iPhones/iPads reachable over USB (-l) or Wi-Fi sync (-n),
    /// deduplicated. Shared by the iPhone provider and the Watch provider
    /// (the Watch is read through its paired iPhone).
    static func discoverUDIDs() -> [String] {
        guard let ideviceID = firstExisting(Self.ideviceIDPaths) else { return [] }
        var udids: [String] = []
        for args in [["-l"], ["-n"]] {
            if let list = run(ideviceID, args: args) {
                for udid in list.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !udid.isEmpty {
                    if !udids.contains(udid) { udids.append(udid) }
                }
            }
        }
        return udids
    }

    public func read() async -> [DeviceBattery] {
        guard let ideviceInfo = Self.firstExisting(Self.ideviceInfoPaths) else {
            return [DeviceBattery(
                id: "ios-missing", name: "iPhone / iPad", kind: .iPhone,
                level: nil, isCharging: nil, source: "Homebrew libimobiledevice (not installed)",
                detail: "Install with: brew install libimobiledevice — this app ships no iOS binary of its own.")]
        }

        let udids = Self.discoverUDIDs()
        if udids.isEmpty {
            return [DeviceBattery(
                id: "ios-none", name: "iPhone / iPad", kind: .iPhone,
                level: nil, isCharging: nil, source: "idevice_id",
                detail: "No iPhone/iPad found. Cable-pair once and tap Trust This Computer, or enable Wi-Fi sync.")]
        }

        return udids.map { udid in
            // Full info, only for name + type. Then the battery domain only.
            let info = Self.run(ideviceInfo, args: ["-u", udid])
            let name = info.flatMap { Self.stringValue(from: $0, key: "DeviceName") } ?? "iPhone / iPad"
            let deviceClass = info.flatMap { Self.stringValue(from: $0, key: "DeviceClass") } ?? ""
            let kind: DeviceKind = deviceClass == "iPad" ? .iPad : .iPhone

            let battery = Self.run(ideviceInfo, args: ["-u", udid, "-q", "com.apple.mobile.battery"])
            let level = battery.flatMap { Self.intValue(from: $0, key: "BatteryCurrentCapacity", range: 0...100) }
            let charging = battery.flatMap { Self.intValue(from: $0, key: "BatteryIsCharging", range: 0...1) }
            return DeviceBattery(
                id: "ios-\(udid)", name: name, kind: kind,
                level: level, isCharging: charging.map { $0 != 0 },
                source: "ideviceinfo (Homebrew libimobiledevice)",
                detail: level == nil ? "Battery reading unavailable for this device." : nil)
        }
    }
}

/// Apple Watch (v2): read through the paired iPhone with our own
/// `watchbattery` helper (Helpers/watchbattery.c), compiled from source
/// during the Xcode build and bundled in the app's Contents/Resources.
/// The helper uses libimobiledevice's public companion_proxy API to ask
/// the iPhone for the battery of the Watch paired with it. The iPhone
/// must be reachable over USB or Wi-Fi sync; an iPhone found only over
/// Bluetooth cannot relay Watch battery. No serial numbers are ever
/// requested or displayed. Any failure returns the honest unavailable
/// row — never a guess.
public struct WatchProvider {
    public init() {}

    /// The helper binary, resolved from this app bundle's Resources at
    /// runtime — never a hardcoded absolute path — so the app works
    /// wherever it is installed. In the widget extension the helper is
    /// absent (it lives in the main app bundle only), so the widget
    /// keeps showing the unavailable row, by design.
    private func helperURL() -> URL? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let url = resources.appendingPathComponent("watchbattery")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// Run the bundled helper with an iPhone UDID (argv array, no shell),
    /// capture stdout and stderr, enforce a 20-second timeout.
    /// Returns stdout on exit 0, otherwise nil plus a short reason string
    /// (exit code + first stderr line) so the row can say WHY it failed
    /// instead of the generic "not run".
    private func runHelper(_ helper: URL, udid: String) -> (output: String?, reason: String?) {
        let process = Process()
        process.executableURL = helper
        process.arguments = [udid]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            return (nil, "could not launch helper: \(error.localizedDescription)")
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
            if process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if process.terminationStatus != 0 {
            let firstLine = errText.split(separator: "\n").first.map(String.init) ?? ""
            let detail = firstLine.isEmpty
                ? "helper exited \(process.terminationStatus) with no error text"
                : "helper exited \(process.terminationStatus): \(firstLine)"
            return (nil, String(detail.prefix(160)))
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        return (String(data: data, encoding: .utf8), nil)
    }

    public func read() async -> [DeviceBattery] {
        guard let helper = helperURL() else {
            return [Self.unavailableRow(detail: "helper missing from app bundle (Contents/Resources/watchbattery)")]
        }
        let udids = IOSDeviceProvider.discoverUDIDs()
        if udids.isEmpty {
            return [Self.unavailableRow(detail: "no iPhone found over USB or Wi-Fi")]
        }
        var rows: [DeviceBattery] = []
        var lastReason: String? = nil
        for udid in udids {
            let (output, reason) = runHelper(helper, udid: udid)
            if let reason { lastReason = reason }
            guard let output else { continue }
            guard let level = IOSDeviceProvider.intValue(from: output, key: "BatteryCurrentCapacity", range: 0...100) else {
                lastReason = "helper ran but printed no BatteryCurrentCapacity"
                continue
            }
            let charging = IOSDeviceProvider.intValue(from: output, key: "BatteryIsCharging", range: 0...1)
            let product = IOSDeviceProvider.stringValue(from: output, key: "ProductType")
            rows.append(DeviceBattery(
                id: "watch-\(udid)", name: "Apple Watch", kind: .watch,
                level: level, isCharging: charging.map { $0 != 0 },
                source: "watchbattery helper (companion_proxy)",
                detail: product.map { "ProductType \($0)" }))
        }
        if rows.isEmpty {
            return [Self.unavailableRow(detail: lastReason ?? "no Watch battery in helper output")]
        }
        return rows
    }

    /// Honest fallback: no helper, no iPhone found, or no watch paired.
    /// The detail says the specific reason, so a failure is diagnosable
    /// from the menu instead of needing a Terminal run.
    public static func unavailableRow(detail: String? = nil) -> DeviceBattery {
        DeviceBattery(
            id: "watch", name: "Apple Watch Series 10", kind: .watch,
            level: nil, isCharging: nil, source: "watchbattery helper (not run)",
            detail: detail ?? "No Watch battery reading. The Watch is read through its paired iPhone (USB cable or Wi-Fi sync — cable-pair once and tap Trust; Bluetooth-only discovery cannot relay Watch battery).")
    }
}
