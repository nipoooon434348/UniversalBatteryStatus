// CleanBattery — CleanBattery/CleanBatteryApp.swift
// Menu-bar app entry point. No window on launch; lives in the menu bar.
// Local network only: a small listener (ShortcutListener, below) accepts
// battery readings pushed by the iPhone Shortcut over the home Wi-Fi.
// No outbound network, no internet host, no background daemon, no login
// item. Refresh is on a 60-second timer while the menu is open, on
// demand, and once per Shortcut post (the post proves the iPhone is
// awake, which is when the Watch can be read through it). A separate
// 5-minute timer only checks whether the evening Apple Watch
// low-battery alert should fire (see EveningWatchAlert below).

import SwiftUI
import AppKit
import Network
import UserNotifications

@main
struct CleanBatteryApp: App {
    @StateObject private var store: BatteryStore
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        let store = BatteryStore()
        _store = StateObject(wrappedValue: store)
        AppDelegate.store = store
    }

    var body: some Scene {
        MenuBarExtra("CleanBattery", systemImage: "battery.100") {
            MenuBarView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var store: BatteryStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar only: no Dock icon, no main window.
        NSApp.setActivationPolicy(.accessory)
        if let store = Self.store {
            ShortcutListener.shared.start(store: store)
            EveningWatchAlert.start(store: store)
        }
    }
}

struct MenuBarView: View {
    @ObservedObject var store: BatteryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CleanBattery").font(.headline)
            Text("Local only — LAN listener for the iPhone Shortcut, no internet, no accounts.")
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
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("iPhone Shortcut").font(.caption).bold()
                Text(ShortcutListener.urlString)
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text("Token: \(String(ShortcutListener.token.prefix(8)))…")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Copy token") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(ShortcutListener.token, forType: .string)
                    }.font(.caption)
                }
                Text("Hourly posts from your iPhone appear here with their time. LAN only — nothing leaves your network.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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

/// LAN-only listener for battery readings pushed by the iPhone Shortcut
/// (see SHORTCUT.md). It listens on a fixed high port and accepts only
/// a POST to /battery carrying the secret token shown in the menu, sent
/// from a private LAN address (10/8, 172.16/12, 192.168/16), IPv6
/// link-local / unique-local, or loopback. It makes no outbound
/// connection and talks to no internet host. The token is generated once
/// on first launch and kept in UserDefaults on this Mac; a sender on the
/// same Wi-Fi without the token cannot inject readings. If the port is
/// already in use, the listener logs the failure and the app otherwise
/// works normally — polling via libimobiledevice is unaffected.
final class ShortcutListener {
    static let shared = ShortcutListener()
    static let port: UInt16 = 48151

    /// Secret token for the Shortcut JSON. Generated once, stored locally.
    static var token: String {
        let key = "cleanbattery.shortcutToken"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        UserDefaults.standard.set(generated, forKey: key)
        return generated
    }

    /// Address the Shortcut posts to, using the Mac's Bonjour hostname.
    static var urlString: String {
        "http://" + hostName + ":" + String(port) + "/battery"
    }

    private static let hostName: String = Host.current().name ?? "localhost"

    private let queue = DispatchQueue(label: "cleanbattery.shortcut-listener")
    private var listener: NWListener?
    private var started = false

    func start(store: BatteryStore) {
        guard !started else { return }
        started = true
        do {
            let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(integerLiteral: Self.port))
            listener.stateUpdateHandler = { state in
                if case let .failed(error) = state {
                    print("CleanBattery: Shortcut listener failed: \(error)")
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection, store: store)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            print("CleanBattery: could not start Shortcut listener: \(error)")
        }
    }

    private func handle(_ connection: NWConnection, store: BatteryStore) {
        guard Self.isPrivatePeer(connection) else {
            connection.cancel()
            return
        }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receive(connection, store: store, buffer: Data(),
                             deadline: Date().addingTimeInterval(10))
            case .failed:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receive(_ connection: NWConnection, store: BatteryStore,
                         buffer: Data, deadline: Date) {
        if Date() > deadline {
            connection.cancel()
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data, !data.isEmpty { buffer.append(data) }
            if let request = Self.parse(buffer), request.complete {
                self.respond(connection, store: store, request: request)
                return
            }
            if isComplete || error != nil || buffer.count >= 65536 {
                connection.cancel()
                return
            }
            self.receive(connection, store: store, buffer: buffer, deadline: deadline)
        }
    }

    private struct HTTPRequest {
        let method: String
        let path: String
        let body: Data
        let complete: Bool
    }

    /// Minimal HTTP request parser. Returns nil while the headers are
    /// incomplete; a request with complete=false while the body is short.
    /// A malformed request comes back complete so it is rejected, not
    /// waited on.
    private static func parse(_ buffer: Data) -> HTTPRequest? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let malformed = HTTPRequest(method: "", path: "", body: Data(), complete: true)
        guard let headerText = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) else {
            return malformed
        }
        let lines = headerText.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let requestLine = lines.first else { return malformed }
        let parts = requestLine.split(separator: " ")
        let method = parts.count > 0 ? String(parts[0]) : ""
        let path = parts.count > 1 ? String(parts[1]) : ""
        var contentLength = 0
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2,
               kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                contentLength = Int(kv[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        let bodyStart = headerEnd.upperBound
        guard buffer.count - bodyStart >= contentLength else {
            return HTTPRequest(method: method, path: path, body: Data(), complete: false)
        }
        return HTTPRequest(method: method, path: path,
                           body: Data(buffer[bodyStart..<(bodyStart + contentLength)]),
                           complete: true)
    }

    private func respond(_ connection: NWConnection, store: BatteryStore, request: HTTPRequest) {
        var status = "400 Bad Request"
        if request.method == "POST", request.path == "/battery",
           let json = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
           let token = json["token"] as? String, token == Self.token,
           let levelNumber = json["level"] as? NSNumber {
            let level = levelNumber.intValue
            if (0...100).contains(level) {
                let kindRaw = (json["kind"] as? String ?? "iPhone").lowercased()
                let kind: DeviceKind
                let defaultName: String
                switch kindRaw {
                case "ipad":
                    kind = .iPad; defaultName = "iPad"
                case "watch":
                    // Accepted for a future Watch-side Shortcut, which
                    // posts the Watch's own level (the iPhone cannot
                    // read it). Not used by the iPhone Shortcut.
                    kind = .watch; defaultName = "Apple Watch"
                default:
                    kind = .iPhone; defaultName = "iPhone"
                }
                let name = json["name"] as? String ?? defaultName
                let charging = (json["charging"] as? NSNumber)?.boolValue
                Task { @MainActor in
                    store.ingestShortcutReading(kind: kind, name: name, level: level, charging: charging)
                    // The post proves the iPhone is awake and on the
                    // network right now — the one window in which the
                    // Wi-Fi read of the iPhone, and the Watch through
                    // it, can succeed. Re-read all devices at once so
                    // the Watch row goes live with the iPhone row
                    // instead of freezing at its last-seen value.
                    store.refresh()
                }
                status = "200 OK"
            }
        } else if request.method == "POST", request.path == "/battery" {
            status = "403 Forbidden"
        }
        let body = status == "200 OK" ? "OK" : "error"
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    /// True when the peer is a private LAN address, IPv6 link-local /
    /// unique-local, or loopback. An unparseable peer is allowed through
    /// — the token is the gate, and failing closed here would silently
    /// break the feature if the address renders in an unexpected form.
    private static func isPrivatePeer(_ connection: NWConnection) -> Bool {
        guard case let .hostPort(host, _) = connection.endpoint else { return true }
        let text = String(describing: host).lowercased()
        if text == "::1" { return true }
        if text.hasPrefix("fe8") || text.hasPrefix("fe9") || text.hasPrefix("fea") || text.hasPrefix("feb")
            || text.hasPrefix("fc") || text.hasPrefix("fd") {
            return true
        }
        let octets = text.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return true }
        if octets[0] == 10 { return true }
        if octets[0] == 127 { return true }
        if octets[0] == 192, octets[1] == 168 { return true }
        if octets[0] == 172, (16...31).contains(octets[1]) { return true }
        return false
    }
}

/// Evening Apple Watch low-battery alert. Between 8 and 10 PM, if the
/// freshest Watch reading is under 40%, post one macOS notification per
/// evening so the Watch can be charged before bed instead of being
/// found low at bedtime. 40% (not the 30% bedtime floor) leaves margin.
/// The reading may be stale — the iPhone locked all evening means no
/// fresh pull — so when it is older than 30 minutes the message says
/// when it was read instead of presenting an old number as current.
/// The check runs on a 5-minute timer (and once shortly after launch);
/// outside the evening window it does nothing. The notification is a
/// local UNUserNotificationCenter post: no network, no account, and it
/// needs the user's notification permission, requested on first launch.
enum EveningWatchAlert {
    private static let dayKey = "cleanbattery.lastEveningWatchAlertDay"
    private static let threshold = 40
    private static let windowHours = 20..<22

    static func start(store: BatteryStore) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                print("CleanBattery: notification authorization failed: \(error)")
            } else if !granted {
                print("CleanBattery: notification authorization not granted")
            }
        }
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in check(store: store) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            Task { @MainActor in check(store: store) }
        }
    }

    @MainActor
    static func check(store: BatteryStore) {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        guard windowHours.contains(hour) else { return }
        guard let reading = store.freshestWatchReading,
              reading.level < threshold else { return }
        let today = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        guard UserDefaults.standard.double(forKey: dayKey) != today else { return }

        let content = UNMutableNotificationContent()
        content.title = "Apple Watch is at \(reading.level)%"
        let ageMinutes = Int(now.timeIntervalSince(reading.at) / 60)
        if ageMinutes >= 30 {
            let time = DateFormatter.localizedString(from: reading.at, dateStyle: .none, timeStyle: .short)
            content.body = "Last read at \(time). Charge it before bed."
        } else {
            content.body = "Charge it before bed."
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: "cleanbattery.eveningWatchAlert",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("CleanBattery: could not post evening Watch alert: \(error)")
            } else {
                // Record the day only once the alert actually posted, so
                // a permission granted late in the evening still alerts.
                UserDefaults.standard.set(today, forKey: dayKey)
            }
        }
    }
}
