// CleanBattery — CleanBattery/MagicAccessoryProvider.swift
// DATA SOURCE: IORegistry, direct IOKit reads — Apple public API, local only.
// No subprocess, no shell, no network.
//
// What this replicates, in our own code, from the AirBattery reference:
// Magic Mouse / Magic Keyboard / Magic Trackpad battery comes from HID
// services in the IORegistry. AirBattery matched the same service classes
// and read the same properties; we do the same, with two safety changes:
//   - no force-unwraps (AirBattery used `as!` throughout — a missing
//     property would crash the app; here a missing property means the
//     device is reported as unavailable, never a crash),
//   - no shell script / log reader. AirBattery also ran a bundled
//     shell script to catch some HID devices; we do NOT replicate
//     that — a shell script parsing system logs is not verifiable
//     here, and the IORegistry path covers the Magic devices.
//
// Service classes matched (public IOKit matching, same as reference):
//   AppleDeviceManagementHIDEventService — current Magic devices
//   AppleBluetoothHIDKeyboard           — older Magic Keyboard
//   BNBTrackpadDevice                   — older Magic Trackpad
//   BNBMouseDevice                      — older Magic Mouse
// Properties read per service:
//   BatteryPercent (Int 0...100), BatteryStatusFlags (Int; 4 means not
//   charging in the reference — we only use it as a charging hint and
//   treat anything else as unknown), DeviceAddress (String),
//   Product (String, e.g. "Magic Keyboard").
// If BatteryPercent is absent the device is listed as unavailable.

import Foundation
import IOKit

public struct MagicAccessoryProvider {
    public init() {}

    private static let serviceClasses = [
        "AppleDeviceManagementHIDEventService",
        "AppleBluetoothHIDKeyboard",
        "BNBTrackpadDevice",
        "BNBMouseDevice",
    ]

    public func read() async -> [DeviceBattery] {
        var rows: [DeviceBattery] = []
        var seen: Set<String> = []
        let port: mach_port_t = {
            if #available(macOS 12.0, *) { return kIOMainPortDefault }
            // swiftlint:disable:next deprecated — macOS 11 fallback only
            return kIOMasterPortDefault
        }()

        for className in Self.serviceClasses {
            var iterator = io_iterator_t()
            guard IOServiceGetMatchingServices(port, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            var object = IOIteratorNext(iterator)
            while object != 0 {
                // Release explicitly per iteration. Do NOT use `defer`
                // here: a defer would run after `object` is reassigned
                // to the next item and would release the wrong object.
                let current = object
                if let row = row(for: current), seen.insert(row.id).inserted {
                    rows.append(row)
                }
                IOObjectRelease(current)
                object = IOIteratorNext(iterator)
            }
        }
        return rows
    }

    private func row(for object: io_object_t) -> DeviceBattery? {
        func intValue(_ key: String) -> Int? {
            guard let value = IORegistryEntryCreateCFProperty(object, key as CFString, kCFAllocatorDefault, 0) else { return nil }
            return value.takeRetainedValue() as? Int
        }
        func stringValue(_ key: String) -> String? {
            guard let value = IORegistryEntryCreateCFProperty(object, key as CFString, kCFAllocatorDefault, 0) else { return nil }
            return value.takeRetainedValue() as? String
        }

        guard let product = stringValue("Product"), !product.contains("Internal") else { return nil }
        let address = stringValue("DeviceAddress")?
            .replacingOccurrences(of: "-", with: ":").uppercased() ?? product
        let level = intValue("BatteryPercent")
        let flags = intValue("BatteryStatusFlags")
        // Reference behaviour: flags == 4 means not charging. Anything
        // else is not a documented charging signal, so report unknown.
        let isCharging: Bool? = (flags == 4) ? false : nil

        return DeviceBattery(
            id: "magic-\(address)", name: product, kind: .magicAccessory,
            level: level, isCharging: isCharging,
            source: "IORegistry HID (\(product))",
            detail: level == nil ? "This Magic accessory did not report a battery percentage." : nil)
    }
}
