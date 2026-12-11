// CleanBattery — CleanBatteryWidget/CleanBatteryWidget.swift
// WidgetKit widget. Reads the same shared model, on demand only.
// IMPORTANT: a WidgetKit extension cannot run the Homebrew CLI subprocess
// reliably, and widgets must not do long-running work. The widget therefore
// shows the Mac + Bluetooth rows (via the shared providers that are
// synchronous and local) and shows iPhone/iPad/Watch as unavailable with
// the note "Open the app for iPhone readings". It never invents a number.
// No network, no App Group data sharing beyond what WidgetKit needs to
// render this snapshot — the snapshot is built in the extension itself.

import WidgetKit
import SwiftUI

struct BatteryEntry: TimelineEntry {
    let date: Date
    let snapshot: BatterySnapshot
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry {
        BatteryEntry(date: Date(), snapshot: BatterySnapshot(devices: []))
    }
    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        Task {
            // Widget reads the same local providers as the app. It does
            // NOT run the Homebrew CLI (extensions must not do long-running
            // subprocess work) — iPhone rows are shown as unavailable here
            // with a note to open the app. Magic accessories use direct
            // IORegistry reads, which work in the extension.
            let mac = await MacBatteryProvider().read()
            let magic = await MagicAccessoryProvider().read()
            let airPods = await AirPodsProvider().read()
            let watch = WatchProvider.unavailableRow()
            let iosNote = DeviceBattery(
                id: "ios-widget", name: "iPhone / iPad", kind: .iPhone,
                level: nil, isCharging: nil, source: "Open the app",
                detail: "iPhone readings are shown in the menu-bar app, not in the widget.")
            let entry = BatteryEntry(
                date: Date(),
                snapshot: BatterySnapshot(devices: mac + magic + airPods + [watch, iosNote]))
            completion(entry)
        }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryEntry>) -> Void) {
        getSnapshot(in: context) { entry in
            // Refresh every 15 minutes at most; WidgetKit may defer this.
            let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

struct CleanBatteryWidgetView: View {
    var entry: BatteryEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CleanBattery").font(.headline)
            if entry.snapshot.devices.isEmpty {
                Text("No devices yet")
            } else {
                ForEach(entry.snapshot.devices.prefix(5)) { device in
                    HStack {
                        Text(device.name).lineLimit(1)
                        Spacer()
                        Text(device.displayLevel).monospacedDigit()
                    }.font(.caption)
                }
            }
            Text("Local only — open the app for iPhone readings")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

@main
struct CleanBatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CleanBatteryWidget", provider: BatteryProvider()) { entry in
            CleanBatteryWidgetView(entry: entry)
        }
        .configurationDisplayName("CleanBattery")
        .description("Battery levels for your Mac and Bluetooth accessories. Local only.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
