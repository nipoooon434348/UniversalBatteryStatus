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
//   - The bundled `comptest` binary for Apple Watch. Its source is only
//     an external gist and cannot be verified, so Watch battery is left
//     unavailable (see WatchProvider below) rather than read through an
//     unverifiable binary.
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
// SANDBOX NOTE: a sandboxed app cannot reliably exec a binary in
// /opt/homebrew/bin, so in the sandboxed build this provider will
// usually fail safe to "unavailable" — see SECURITY.md. Mac, Magic and
// (where available) AirPods rows are unaffected.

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

    private func firstExisting(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Run a binary with an argv array (no shell), capture stdout, enforce timeout.
    private func run(_ path: String, args: [String], timeoutSeconds: TimeInterval = 5) -> String? {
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
    private func stringValue(from output: String, key: String) -> String? {
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0] == key else { continue }
            return parts[1]
        }
        return nil
    }

    private func intValue(from output: String, key: String, range: ClosedRange<Int>) -> Int? {
        guard let raw = stringValue(from: output, key: key),
              let value = Int(raw), range.contains(value) else { return nil }
        return value
    }

    public func read() async -> [DeviceBattery] {
        guard let ideviceID = firstExisting(Self.ideviceIDPaths),
              let ideviceInfo = firstExisting(Self.ideviceInfoPaths) else {
            return [DeviceBattery(
                id: "ios-missing", name: "iPhone / iPad", kind: .iPhone,
                level: nil, isCharging: nil, source: "Homebrew libimobiledevice (not installed)",
                detail: "Install with: brew install libimobiledevice — this app ships no iOS binary of its own.")]
        }

        // USB (-l) and Wi-Fi sync (-n) discovery, deduplicated. Either
        // call failing means "no devices found that way", not an error.
        var udids: [String] = []
        for args in [["-l"], ["-n"]] {
            if let list = run(ideviceID, args: args) {
                for udid in list.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !udid.isEmpty {
                    if !udids.contains(udid) { udids.append(udid) }
                }
            }
        }
        if udids.isEmpty {
            return [DeviceBattery(
                id: "ios-none", name: "iPhone / iPad", kind: .iPhone,
                level: nil, isCharging: nil, source: "idevice_id",
                detail: "No iPhone/iPad found. Cable-pair once and tap Trust This Computer, or enable Wi-Fi sync. In the sandboxed build this may also mean the app could not run the Homebrew tool — see README.")]
        }

        return udids.map { udid in
            // Full info, only for name + type. Then the battery domain only.
            let info = run(ideviceInfo, args: ["-u", udid])
            let name = info.flatMap { stringValue(from: $0, key: "DeviceName") } ?? "iPhone / iPad"
            let deviceClass = info.flatMap { stringValue(from: $0, key: "DeviceClass") } ?? ""
            let kind: DeviceKind = deviceClass == "iPad" ? .iPad : .iPhone

            let battery = run(ideviceInfo, args: ["-u", udid, "-q", "com.apple.mobile.battery"])
            let level = battery.flatMap { intValue(from: $0, key: "BatteryCurrentCapacity", range: 0...100) }
            let charging = battery.flatMap { intValue(from: $0, key: "BatteryIsCharging", range: 0...1) }
            return DeviceBattery(
                id: "ios-\(udid)", name: name, kind: kind,
                level: level, isCharging: charging.map { $0 != 0 },
                source: "ideviceinfo (Homebrew libimobiledevice)",
                detail: level == nil ? "Battery reading unavailable for this device." : nil)
        }
    }
}

/// Apple Watch: AirBattery read Watch battery through a bundled
/// `comptest` binary whose source is only an external gist — that
/// cannot be verified, so we do NOT replicate it. There is also no
/// public macOS API for Watch battery (the Watch pairs with the
/// iPhone, not the Mac). Return an honest unavailable row — never a guess.
public enum WatchProvider {
    public static func unavailableRow() -> DeviceBattery {
        DeviceBattery(
            id: "watch", name: "Apple Watch Series 10", kind: .watch,
            level: nil, isCharging: nil, source: "none — no verifiable source",
            detail: "Watch battery was read in AirBattery via an unverifiable bundled binary; this app leaves it unavailable rather than using that binary.")
    }
}
