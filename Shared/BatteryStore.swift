// CleanBattery — Shared/BatteryStore.swift
//
// Orchestrates the providers. Runs each provider, collects only
// DeviceBattery values, and never lets one provider's failure affect the
// others. No network, no disk writes, no subprocess other than the
// Homebrew libimobiledevice CLI, system_profiler, and the bundled
// watchbattery helper (see the providers).

import Foundation

/// Runs all providers on a background queue and returns a snapshot.
/// Callers must call this on demand / on a timer; there is no background
/// daemon, no launch agent, and no scheduled network check.
@MainActor
public final class BatteryStore: ObservableObject {
    @Published public private(set) var snapshot = BatterySnapshot(devices: [])

    private let mac = MacBatteryProvider()
    private let ios = IOSDeviceProvider()
    private let magic = MagicAccessoryProvider()
    private let airPods = AirPodsProvider()
    private let watch = WatchProvider()

    public init() {}

    public func refresh() {
        // Capture the providers (plain structs, no shared mutable state)
        // into locals first, so the detached task does not touch
        // MainActor-isolated state. Only the final snapshot assignment
        // runs back on the main actor, via a weak self capture.
        let mac = self.mac
        let ios = self.ios
        let magic = self.magic
        let airPods = self.airPods
        let watch = self.watch
        Task.detached(priority: .userInitiated) {
            let macDevices = await mac.read()
            let iosDevices = await ios.read()
            let magicDevices = await magic.read()
            let airPodsDevices = await airPods.read()
            let watchDevices = await watch.read()
            let snapshot = BatterySnapshot(devices:
                macDevices + iosDevices + magicDevices + airPodsDevices
                + watchDevices)
            await MainActor.run { [weak self] in
                self?.snapshot = snapshot
            }
        }
    }
}
