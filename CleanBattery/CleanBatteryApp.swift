// CleanBattery — CleanBattery/CleanBatteryApp.swift
// Menu-bar app entry point. No window on launch; lives in the menu bar.
// No network, no background daemon, no login item. Refresh is on a
// 60-second timer while the menu is open, plus on demand.

import SwiftUI
import AppKit

@main
struct CleanBatteryApp: App {
    @StateObject private var store = BatteryStore()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("CleanBattery", systemImage: "battery.100") {
            MenuBarView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar only: no Dock icon, no main window.
        NSApp.setActivationPolicy(.accessory)
    }
}

struct MenuBarView: View {
    @ObservedObject var store: BatteryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CleanBattery").font(.headline)
            Text("Local only — no network, no accounts.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            if store.snapshot.devices.isEmpty {
                Text("No devices yet — refreshing…")
            } else {
                ForEach(store.snapshot.devices) { device in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(device.name).font(.body)
                            Text(device.source).font(.caption).foregroundStyle(.secondary)
                            if let detail = device.detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(device.displayLevel)
                            .font(.body.monospacedDigit())
                        if device.isCharging == true {
                            Text("Charging").font(.caption)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button("Refresh") { store.refresh() }
                Button("Quit") { NSApp.terminate(nil) }
            }
            Text("Updated \(store.snapshot.updatedAt, style: .time)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(width: 340)
        .onAppear { store.refresh() }
        // Refresh every 60 seconds while the menu is open, like the
        // reference app's ~1-minute update interval. No background timer
        // runs when the menu is closed.
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
            store.refresh()
        }
    }
}
