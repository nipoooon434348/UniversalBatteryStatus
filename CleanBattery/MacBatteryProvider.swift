// CleanBattery — CleanBattery/MacBatteryProvider.swift
// DATA SOURCE: IOKit IOPowerSources — Apple public API, local only.
// Reads the Mac's own internal battery. No entitlements beyond App Sandbox
// are required for this call on macOS 14+.
// This is the one provider that is known-good on public API alone.

import Foundation
import IOKit.ps

public struct MacBatteryProvider {
    public init() {}

    public func read() async -> [DeviceBattery] {
        // IOPSCopyPowerSourcesInfo / IOPSGetPowerSourceDescription are
        // synchronous C APIs; call them on a background thread (see BatteryStore).
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              let first = sources.first,
              let desc = IOPSGetPowerSourceDescription(blob, first)?.takeUnretainedValue() as? [String: Any]
        else {
            return [DeviceBattery(
                id: "mac", name: "This Mac", kind: .mac,
                level: nil, isCharging: nil, source: "IOKit IOPowerSources",
                detail: "No internal battery found (desktop Mac) or IOKit returned no sources.")]
        }

        let capacity = desc[kIOPSCurrentCapacityKey as String] as? Int
        let maxCapacity = desc[kIOPSMaxCapacityKey as String] as? Int
        let isCharging = desc[kIOPSIsChargingKey as String] as? Bool

        // Prefer the percentage the OS itself reports; fall back to
        // current/max only if that key is absent. Never divide by zero.
        let level: Int?
        if let capacity, let maxCapacity, maxCapacity > 0 {
            level = Int(round(Double(capacity) / Double(maxCapacity) * 100))
        } else {
            level = nil
        }

        return [DeviceBattery(
            id: "mac", name: "This Mac", kind: .mac,
            level: level, isCharging: isCharging, source: "IOKit IOPowerSources")]
    }
}
