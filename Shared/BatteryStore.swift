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

    /// Last live reading per device id, in memory only (never written to
    /// disk). A device that goes quiet — locked iPhone, AirPods back in
    /// the case — keeps showing its last reading, marked with the time
    /// it was last seen, instead of vanishing. Nothing is ever invented:
    /// only a level actually read earlier is shown, and its age is shown
    /// with it. The cache starts empty on every launch.
    private var lastSeen: [String: (device: DeviceBattery, at: Date)] = [:]

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    public init() {}

    /// Merge a fresh provider pass with the last-reading cache. Live rows
    /// (level != nil) refresh the cache; a placeholder row (level == nil,
    /// e.g. "No iPhone/iPad found") is replaced by the cached rows of the
    /// same kind, marked stale; devices with no row at all this pass are
    /// appended from the cache, also marked stale.
    private func mergedWithCache(fresh: [DeviceBattery], now: Date) -> [DeviceBattery] {
        for row in fresh where row.level != nil {
            lastSeen[row.id] = (row, now)
        }
        var result: [DeviceBattery] = []
        var included = Set<String>()
        for row in fresh {
            guard row.level == nil else {
                result.append(row)
                included.insert(row.id)
                continue
            }
            // Placeholder: swap in cached rows of the same kind, if any.
            let cached = lastSeen.values
                .filter { $0.device.kind == row.kind }
                .sorted { $0.at < $1.at }
            if cached.isEmpty {
                result.append(row)
                included.insert(row.id)
            } else {
                for entry in cached where !included.contains(entry.device.id) {
                    result.append(staleCopy(entry))
                    included.insert(entry.device.id)
                }
            }
        }
        // Devices with no row at all this pass (e.g. AirPods disconnected).
        for entry in lastSeen.values.sorted(by: { $0.at < $1.at })
        where !included.contains(entry.device.id) {
            result.append(staleCopy(entry))
            included.insert(entry.device.id)
        }
        return result
    }

    private func staleCopy(_ entry: (device: DeviceBattery, at: Date)) -> DeviceBattery {
        let d = entry.device
        return DeviceBattery(
            id: d.id, name: d.name, kind: d.kind,
            level: d.level, isCharging: d.isCharging, source: d.source,
            detail: "Last seen \(Self.timeFormatter.string(from: entry.at))")
    }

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
            let fresh = macDevices + iosDevices + magicDevices + airPodsDevices + watchDevices
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = BatterySnapshot(devices: self.mergedWithCache(fresh: fresh, now: Date()))
            }
        }
    }
}
