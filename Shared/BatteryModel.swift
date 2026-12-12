// CleanBattery — Shared/BatteryModel.swift
//
// Shared data model used by both the menu-bar app and the WidgetKit widget.
// No network, no telemetry, no persistence to disk beyond App Group-free
// in-memory state. Nothing here leaves the Mac.
//
// DATA SOURCES (each provider is a separate file, marked at the top):
//  1. Mac internal battery      — IOKit IOPowerSources (public API)
//  2. Magic accessories         — IORegistry HID services (public IOKit)
//  3. AirPods / Bluetooth       — system_profiler SPBluetoothDataType JSON
//  4. iPhone / iPad             — Homebrew libimobiledevice CLI, invoked as a
//                                 subprocess, output parsed as text only
//  5. Apple Watch               — bundled `watchbattery` helper
//                                 (Helpers/watchbattery.c, built from
//                                 source), via libimobiledevice's
//                                 companion_proxy through the paired iPhone
//
// Honesty rule enforced by this type: a battery level is either a real
// integer 0...100 obtained from one of the sources above, or nil.
// `nil` is displayed as "Not connected / unavailable", never as 0% or a guess.

import Foundation

/// What kind of device a row represents.
public enum DeviceKind: String, Codable, CaseIterable {
    case mac
    case iPhone
    case iPad
    case watch
    case airPods
    case magicAccessory   // Magic Mouse / Magic Keyboard / Magic Trackpad
    case otherBluetooth
}

/// One row in the menu bar / widget.
public struct DeviceBattery: Identifiable, Codable, Equatable {
    public let id: String          // stable id, e.g. UDID, Bluetooth address, "mac"
    public let name: String        // display name, from the OS / device only
    public let kind: DeviceKind
    public let level: Int?         // 0...100, or nil = unknown / unavailable
    public let isCharging: Bool?   // nil = unknown
    public let source: String      // human-readable provenance, e.g. "IOKit", "ideviceinfo"
    public let detail: String?     // why unavailable, if level == nil

    public init(id: String, name: String, kind: DeviceKind,
                level: Int?, isCharging: Bool?, source: String, detail: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        // Clamp defensively: a provider must never be able to inject 101% etc.
        self.level = level.map { min(100, max(0, $0)) }
        self.isCharging = isCharging
        self.source = source
        self.detail = detail
    }

    /// Display text. Never invents a number.
    public var displayLevel: String {
        guard let level else { return "—" }
        return "\(level)%"
    }
}

/// Snapshot handed to the UI. Built fresh on every refresh; nothing cached
/// to disk, nothing sent anywhere.
public struct BatterySnapshot: Codable, Equatable {
    public let devices: [DeviceBattery]
    public let updatedAt: Date
    public init(devices: [DeviceBattery], updatedAt: Date = Date()) {
        self.devices = devices
        self.updatedAt = updatedAt
    }
}
