//
//  PhoneHotspotMonitor.swift
//  airsync-mac
//
//  Fork: holds the phone's hotspot state for the menu bar switch, and joins the hotspot as soon
//  as it turns on (DOCUMENTATION.md section 31). Decisions are in PhoneHotspot.swift.
//

import Foundation
import Combine

final class PhoneHotspotMonitor: ObservableObject {
    static let shared = PhoneHotspotMonitor()
    static let nameKey = "phoneHotspotName"
    static let autoJoinKey = "joinPhoneHotspot"
    /// The switch shows "turning on/off" for at most this long while waiting for the phone.
    static let pendingTimeout: TimeInterval = 25

    /// Nil until the phone reports, and again after it disconnects.
    @Published private(set) var isOn: Bool?
    /// The state the Mac asked for and hasn't heard back yet.
    @Published private(set) var pending: Bool?
    @Published private(set) var joining = false

    private var lastReport: PhoneHotspot.Report?
    private var requestedAt: Date?
    private var pendingTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    /// Fork: forgets the state only once the phone has stayed away this long. Moving from Wi-Fi to
    /// Bluetooth clears the device for a moment, and the report that arrived just before was lost.
    private static let forgetAfter: TimeInterval = 15
    private var forgetTimer: Timer?

    private init() {
        UserDefaults.standard.register(defaults: [Self.autoJoinKey: true])
        AppState.shared.$device
            .receive(on: DispatchQueue.main)
            .sink { [weak self] device in
                guard let self else { return }
                self.forgetTimer?.invalidate()
                self.forgetTimer = nil
                guard device == nil else { return }
                self.forgetTimer = Timer.scheduledTimer(withTimeInterval: Self.forgetAfter, repeats: false) { [weak self] _ in
                    DispatchQueue.main.async {
                        guard AppState.shared.device == nil else { return }
                        self?.reset()
                    }
                }
            }
            .store(in: &cancellables)
    }

    var ssid: String { UserDefaults.standard.string(forKey: Self.nameKey)?.trimmingCharacters(in: .whitespaces) ?? "" }
    var autoJoin: Bool { UserDefaults.standard.bool(forKey: Self.autoJoinKey) }

    func update(_ report: PhoneHotspot.Report) {
        DispatchQueue.main.async {
            self.lastReport = report
            self.isOn = report.on
            if self.pending == report.on { self.clearPending() }
            print("[hotspot] Phone hotspot is \(report.on ? "on" : "off")")
            self.joinIfNeeded()
        }
    }

    /// The menu bar switch: asks the phone's routine and remembers that this Mac asked.
    func request(on: Bool, to device: ConnectedDevice?) {
        if on { requestedAt = Date() }
        pending = on
        pendingTimer?.invalidate()
        pendingTimer = Timer.scheduledTimer(withTimeInterval: Self.pendingTimeout, repeats: false) { [weak self] _ in
            DispatchQueue.main.async { self?.clearPending() }
        }
        HotspotRequester.request(on: on, to: device)
    }

    private func clearPending() {
        pending = nil
        pendingTimer?.invalidate()
        pendingTimer = nil
    }

    private func reset() {
        isOn = nil
        lastReport = nil
        clearPending()
    }

    private func joinIfNeeded() {
        guard let report = lastReport, !joining else { return }
        let ssid = self.ssid
        let requestedAt = self.requestedAt
        let autoJoin = self.autoJoin
        DispatchQueue.global(qos: .userInitiated).async {
            let decide = { () -> Bool in
                PhoneHotspot.shouldJoin(
                    report: report,
                    macOnHotspot: PhoneHotspot.isOnHotspot(macAddresses: HotspotJoiner.macIPv4Addresses(), phoneAddresses: report.addresses),
                    macHasWiFi: HotspotJoiner.isAssociated(),
                    requestedAt: requestedAt,
                    now: Date(),
                    autoJoin: autoJoin,
                    ssid: ssid
                )
            }
            guard decide() else { return }
            DispatchQueue.main.async { self.joining = true }
            HotspotJoiner.join(ssid: ssid, phoneAddresses: report.addresses)
            DispatchQueue.main.async {
                self.joining = false
                self.requestedAt = nil
            }
        }
    }
}
