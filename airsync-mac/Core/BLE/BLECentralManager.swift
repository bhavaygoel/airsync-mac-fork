import Foundation
import CoreBluetooth
import Combine
import AppKit

class BLECentralManager: NSObject, ObservableObject {
    static let shared = BLECentralManager()
    
    private var centralManager: CBCentralManager!
    private var discoveredPeripheral: CBPeripheral?
    
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    // Fork: reassembly that starts over on each new message, and packets waiting for the link
    private var assemblers: [CBUUID: BLEMessageAssembler] = [:]
    private var pendingWrites: [(uuid: CBUUID, packet: Data)] = []
    private static let maxPendingWrites = 4096
    private var discoveredServices: Set<CBUUID> = []
    private var requestedServices: Set<CBUUID> = []
    private var hasAttemptedAuth = false
    // Fork: encryption for this connection (see BLESecureChannel). Nothing is sent without it.
    private var secure = BLESecureLink()
    private let expectedServiceCount = 4
    
    @Published var connectionStatus: BLEConnectionStatus = .disconnected
    @Published var connectedDeviceName: String? = nil
    struct BLEDiscoveryRecord {
        let peripheral: CBPeripheral
        var lastSeen: Date
    }
    
    @Published var discoveredPeripherals: [String: BLEDiscoveryRecord] = [:]
    @Published var connectingDeviceUUID: String? = nil
    
    var isManuallyDisconnected = false
    /// Fork: the last reason a found device was passed over, so each reason is logged once.
    private var lastSkip: String?

    private func logSkip(_ reason: String, _ name: String) {
        let line = "Not connecting to \(name): \(reason)"
        guard line != lastSkip else { return }
        lastSkip = line
        ForkLog.ble(line)
    }

    /// Fork: logs an unreadable signal strength once per link instead of every read.
    private var loggedRSSIFailure = false
    
    var isConnected: Bool {
        connectionStatus != .disconnected && connectionStatus != .scanning
    }

    var isAuthenticated: Bool {
        connectionStatus == .authenticated
    }
    
    enum BLEConnectionStatus: Equatable {
        case disconnected
        case scanning
        case connected
        case authenticated
    }
    
    private var cancellables = Set<AnyCancellable>()
    private var scanTimer: Timer?
    private var connectionTimer: Timer?
    private var watchdogTimer: Timer?
    private var identityTimer: Timer?
    private var identityPending = false
    /// The id the device sent, once it has (nil until then). It can arrive just before the
    /// handshake's last step is seen here.
    private var reportedIdentity: String?? = nil
    private var ignoredPeripherals = BLEStandbyPolicy.IgnoreList()
    static let mainDeviceIDKey = "bleMainDeviceID"
    
    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: nil)
        DispatchQueue.main.async { [weak self] in
            self?.setupWifiStabilityObserver()
            self?.observeWake()
        }
    }

    /// Fork: how long a link that was up before the Mac slept may stay quiet after wake. The
    /// phone's heartbeat comes every 5 s without Wi-Fi and every 30 s with it.
    static let wakeCheckSeconds: TimeInterval = 40

    /// Fork: a Bluetooth link from before sleep often died while the Mac slept, but macOS can be
    /// slow to say so. Until it did, the Mac kept showing the phone as connected, refused a
    /// manual connect ("Already connecting or connected") and didn't scan, so the phone could
    /// only come back by hand. After wake the link has to prove itself: a dead peripheral is
    /// dropped at once, and a live one must be heard from within `wakeCheckSeconds`.
    private func observeWake() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLinkAfterWake() }
        }
    }

    private func checkLinkAfterWake() {
        let status = connectionStatus
        guard status == .connected || status == .authenticated else {
            if AppState.shared.isBLEAutoConnectEnabled && !isManuallyDisconnected {
                ForkLog.ble("Mac woke up; scanning for the phone")
                startScanning()
            }
            return
        }
        guard let peripheral = discoveredPeripheral, peripheral.state == .connected else {
            ForkLog.ble("Mac woke up and the Bluetooth link is gone; looking for the phone again")
            if let peripheral = discoveredPeripheral {
                // macOS may never report this disconnect, so run the same cleanup now; it
                // clears the Bluetooth device from the app and starts scanning again.
                centralManager.cancelPeripheralConnection(peripheral)
                centralManager(centralManager, didDisconnectPeripheral: peripheral, error: nil)
            } else {
                connectionStatus = .disconnected
                startScanning()
            }
            return
        }
        ForkLog.ble("Mac woke up; waiting up to \(Int(Self.wakeCheckSeconds))s to hear from the phone")
        resetWatchdog(timeout: Self.wakeCheckSeconds)
        peripheral.readRSSI()
    }
    
    /// Fork: Bluetooth stays connected as a standby while Wi-Fi works (BLEStandbyPolicy), so it
    /// is no longer dropped when Wi-Fi connects. Instead, when a Wi-Fi device connects and no
    /// Bluetooth link is up, the Mac starts looking for the phone so the standby link is ready.
    private func setupWifiStabilityObserver() {
        AppState.shared.$device
            .receive(on: DispatchQueue.main)
            .sink { [weak self] device in
                guard let self, device?.isRegularConnection == true else { return }
                if !self.isConnected && AppState.shared.isBLEEnabled && AppState.shared.isBLEAutoConnectEnabled
                    && !self.isManuallyDisconnected {
                    self.startScanning()
                }
            }
            .store(in: &cancellables)
    }

    func startScanning() {
        guard centralManager.state == .poweredOn else {
            ForkLog.ble("Not scanning: Bluetooth isn't on (state \(centralManager.state.rawValue))")
            return
        }
        
        // Fork: scans while Wi-Fi is connected too, to set up the standby link (BLEStandbyPolicy).
        guard !isConnected else { return }

        ForkLog.ble("Starting scan...")
        connectionStatus = .scanning
        
        centralManager.stopScan()
        scanTimer?.invalidate()
        scanTimer = nil
        
        centralManager.scanForPeripherals(withServices: [BLEConstants.serviceSystem], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        
        // Restart scan periodically to avoid stale states
        scanTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                // Skip restart cycle when already connected — nothing to rediscover
                guard self.connectionStatus == .scanning else { return }

                // Prune stale devices older than 25 seconds
                let now = Date()
                let staleUUIDs = self.discoveredPeripherals.filter { now.timeIntervalSince($1.lastSeen) > 15.0 }.map { $0.key }
                for uuid in staleUUIDs {
                    self.discoveredPeripherals.removeValue(forKey: uuid)
                }

                self.centralManager.stopScan()
                self.centralManager.scanForPeripherals(withServices: [BLEConstants.serviceSystem], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            }
        }
    }
    
    func stopScanning() {
        scanTimer?.invalidate()
        scanTimer = nil
        centralManager.stopScan()
        if connectionStatus == .scanning {
            connectionStatus = .disconnected
        }
    }
    
    func disconnect() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        isManuallyDisconnected = true
        
        if let peripheral = discoveredPeripheral {
            closeLink(peripheral, clearDelegate: true)
        }
        connectionStatus = .disconnected
        connectingDeviceUUID = nil
        discoveredPeripherals.removeAll()
        
        DispatchQueue.main.async {
            if AppState.shared.device?.ipAddress == "Bluetooth LE" || AppState.shared.device?.ipAddress == "BLE" {
                AppState.shared.device = nil
            }
        }
        
        // Resume scanning to immediately show nearby devices in the unpaired list
        if AppState.shared.isBLEEnabled {
            startScanning()
        }
    }
    
    /// Fork: whether the phone takes WebSocket-protocol messages over Bluetooth (section 22c).
    var supportsMessages: Bool {
        isAuthenticated && characteristics[BLEConstants.charMessageWrite] != nil
    }

    /// Fork: sends one WebSocket-protocol JSON message over the encrypted link.
    @discardableResult
    func sendMessage(_ json: Data) -> Bool {
        guard supportsMessages else { return false }
        sendSealed(characteristicUUID: BLEConstants.charMessageWrite, message: json)
        return true
    }

    /// Sends a small value. Fork: sealed and packetized like every other message, never raw.
    func write(characteristicUUID: CBUUID, data: Data) {
        sendSealed(characteristicUUID: characteristicUUID, message: data)
    }
    
    /// Sends a text message in packets. Fork: packets go as writes without response, paced by
    /// CoreBluetooth's flow control (`canSendWriteWithoutResponse`, `peripheralIsReady`), so
    /// several can leave per connection event instead of one per round trip. The link layer still
    /// acknowledges every packet, so they aren't lost while the connection holds.
    func writeChunked(characteristicUUID: CBUUID, payload: String) {
        sendSealed(characteristicUUID: characteristicUUID, message: Data(payload.utf8))
    }

    /// Fork: every message is sealed for this connection first. Before the handshake has
    /// finished there is no session, and the message is dropped rather than sent in the clear.
    private func sendSealed(characteristicUUID: CBUUID, message: Data) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.sendSealed(characteristicUUID: characteristicUUID, message: message) }
            return
        }
        guard let sealed = secure.seal(message, channel: characteristicUUID.uuidString) else {
            ForkLog.ble("Not sent on \(characteristicUUID): the link isn't encrypted yet")
            return
        }
        sendPackets(characteristicUUID: characteristicUUID, message: sealed)
    }

    /// Splits a message (already sealed, or a handshake frame) into packets and queues them.
    private func sendPackets(characteristicUUID: CBUUID, message: Data) {
        resetWatchdog()
        guard let peripheral = discoveredPeripheral, let char = characteristics[characteristicUUID] else { return }
        // Packets stay within one ATT packet (MTU - 3): the phone doesn't handle long writes
        let length = peripheral.maximumWriteValueLength(for: .withoutResponse)
        let packets = BLEPacketing.split(message, maxPacketLength: length)
        guard !packets.isEmpty else {
            if !message.isEmpty { ForkLog.ble("Message too large for Bluetooth, not sent (\(message.count) bytes)") }
            return
        }
        guard char.properties.contains(.writeWithoutResponse) else {
            // CoreBluetooth queues writes with response and sends them in order
            packets.forEach { peripheral.writeValue($0, for: char, type: .withResponse) }
            return
        }
        guard pendingWrites.count + packets.count <= Self.maxPendingWrites else {
            ForkLog.ble("Send queue full, message dropped")
            return
        }
        pendingWrites.append(contentsOf: packets.map { (uuid: characteristicUUID, packet: $0) })
        drainPendingWrites()
    }

    private func drainPendingWrites() {
        guard let peripheral = discoveredPeripheral else {
            pendingWrites.removeAll()
            return
        }
        var sent = 0
        while sent < pendingWrites.count, peripheral.canSendWriteWithoutResponse {
            let next = pendingWrites[sent]
            sent += 1
            guard let char = characteristics[next.uuid] else { continue }
            peripheral.writeValue(next.packet, for: char, type: .withoutResponse)
        }
        pendingWrites.removeFirst(sent)
    }
    
    var discoveredBLEDevices: [DiscoveredDevice] {
        let token = UserDefaults.standard.string(forKey: "bleAuthToken") ?? ""
        if token.isEmpty {
            return []
        }
        
        let preferredName = AppState.getPreferredDeviceName(fallback: nil)
        return discoveredPeripherals.values.map { record in
            DiscoveredDevice(
                deviceId: record.peripheral.identifier.uuidString,
                name: preferredName.isEmpty ? (record.peripheral.name ?? "Android Device") : preferredName,
                ips: ["Bluetooth LE"],
                port: 0,
                type: "ble",
                lastSeen: record.lastSeen
            )
        }
    }
    
    func connectManually(toUuid uuidStr: String) {
        let token = UserDefaults.standard.string(forKey: "bleAuthToken") ?? ""
        if token.isEmpty {
            ForkLog.ble("Cannot connect manually: Devices have never been paired via QR/Wi-Fi before.")
            return
        }
        
        guard connectionStatus == .disconnected || connectionStatus == .scanning else {
            ForkLog.ble("Already connecting or connected (status: \(connectionStatus))")
            return
        }
        
        guard let record = discoveredPeripherals[uuidStr] else { return }
        let peripheral = record.peripheral
        ForkLog.ble("Manual connection requested for \(peripheral.name ?? "Unknown")")
        
        isManuallyDisconnected = false
        discoveredPeripheral = peripheral
        centralManager.stopScan()
        scanTimer?.invalidate()
        scanTimer = nil
        
        connectingDeviceUUID = uuidStr
        centralManager.connect(peripheral, options: [
            CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
        ])
        
        connectionTimer?.invalidate()
        connectionTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            ForkLog.ble("Manual connection timed out, cancelling...")
            if let p = self.discoveredPeripheral {
                p.delegate = nil
                self.centralManager.cancelPeripheralConnection(p)
            }
            self.discoveredPeripheral = nil
            self.connectingDeviceUUID = nil
            self.connectionStatus = .disconnected
            self.characteristics.removeAll()
            self.discoveredServices.removeAll()
            self.hasAttemptedAuth = false
            self.secure.reset()
        }
    }
    
    /// Fork: how long a device may take from connecting to passing the handshake and saying it
    /// is the main phone. A far or wrong device (the Pad at -95 dBm) held the only slot for the
    /// full 120 s before.
    static let handshakeSeconds: TimeInterval = 20

    private func resetWatchdog(timeout explicitTimeout: TimeInterval? = nil) {
        let authenticated = isAuthenticated
        let timeout = explicitTimeout ?? (authenticated ? 120.0 : Self.handshakeSeconds)
        DispatchQueue.main.async { [weak self] in
            self?.watchdogTimer?.invalidate()
            self?.watchdogTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
                // Fork: not a manual disconnect, so auto-connect tries again.
                if authenticated {
                    ForkLog.ble("Heartbeat timeout (\(Int(timeout))s), disconnecting...")
                    self?.drop(reason: "no heartbeat", ignore: false)
                } else {
                    ForkLog.ble("The device didn't finish connecting within \(Int(timeout))s, disconnecting")
                    self?.drop(reason: "didn't finish connecting", ignore: false)
                }
            }
        }
    }
}

extension BLECentralManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if AppState.shared.isBLEEnabled {
                ForkLog.ble("Bluetooth powered on, starting scan")
                startScanning()
            }
        } else {
            ForkLog.ble("Bluetooth state changed: \(central.state.rawValue)")
            connectionStatus = .disconnected
        }
    }
    
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "Unknown"
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let uuidStr = peripheral.identifier.uuidString
        let isNewDevice = discoveredPeripherals[uuidStr] == nil
        if isNewDevice {
            ForkLog.ble("Discovered \(name) with RSSI: \(RSSI), Services: \(serviceUUIDs.map { $0.uuidString }.joined(separator: ", "))")
        }
        
        DispatchQueue.main.async {
            self.discoveredPeripherals[uuidStr] = BLEDiscoveryRecord(peripheral: peripheral, lastSeen: Date())
        }
        
        // Fork: every reason to pass a device over is logged (once per change), so a phone that
        // is found but never connected shows why.
        guard AppState.shared.isBLEAutoConnectEnabled else { logSkip("auto-connect is off in settings", name); return }
        guard !isManuallyDisconnected else { logSkip("you pressed Disconnect; a Wi-Fi connection or Connect turns it back on", name); return }
        do {
            guard connectionStatus == .disconnected || connectionStatus == .scanning else { logSkip("already \(connectionStatus)", name); return }
            guard discoveredPeripheral == nil else { logSkip("busy with another device", name); return }

            // Fork: connects while Wi-Fi works too (standby link), but skips a device that turned
            // out not to be the main phone (the Pad shares the pairing key).
            if ignoredPeripherals.isIgnored(uuidStr, at: Date()) { logSkip("skipped for a while (not the main phone, or an old macOS pairing)", name); return }
            
            let token = UserDefaults.standard.string(forKey: "bleAuthToken") ?? ""
            if token.isEmpty {
                logSkip("never paired over Wi-Fi on this Mac, so there is no key", name)
                return
            }
            lastSkip = nil
            
            discoveredPeripheral = peripheral
            centralManager.stopScan()
            scanTimer?.invalidate()
            scanTimer = nil
            
            ForkLog.ble("Attempting auto-connect to \(name)...")
            centralManager.connect(peripheral, options: [
                CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
            ])
            
            // CoreBluetooth connect() has no timeout — it can hang forever with stale pairing data.
            connectionTimer?.invalidate()
            connectionTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                ForkLog.ble("Connection timed out, cancelling and retrying...")
                if let p = self.discoveredPeripheral {
                    p.delegate = nil
                    self.centralManager.cancelPeripheralConnection(p)
                }
                self.discoveredPeripheral = nil
                self.connectionStatus = .disconnected
                self.characteristics.removeAll()
                self.discoveredServices.removeAll()
                self.hasAttemptedAuth = false
                self.secure.reset()
                
                if AppState.shared.isBLEAutoConnectEnabled && !self.isManuallyDisconnected {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        self.startScanning()
                    }
                }
            }
        }
    }
    
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        loggedRSSIFailure = false
        connectionTimer?.invalidate()
        connectionTimer = nil
        connectingDeviceUUID = nil
        discoveredServices.removeAll()
        requestedServices.removeAll()
        characteristics.removeAll()
        hasAttemptedAuth = false
        secure.reset()
        let name = peripheral.name ?? "Unknown Device"
        let maxWrite = peripheral.maximumWriteValueLength(for: .withoutResponse)
        ForkLog.ble("Connected to \(name), Max Write Length: \(maxWrite)")
        connectionStatus = .connected
        peripheral.delegate = self
        peripheral.discoverServices(BLEConstants.allServices)
        
        resetWatchdog()
    }
    
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        peripheral.delegate = nil
        connectionTimer?.invalidate()
        connectionTimer = nil
        connectingDeviceUUID = nil
        ForkLog.ble("Failed to connect: \(error?.localizedDescription ?? "Unknown error")")
        // Fork: AirSync's own Bluetooth link needs no pairing, but once the phone is paired with
        // the Mac in System Settings (for calls or audio), macOS uses that pairing for every
        // link to it. After the phone forgets it, macOS refuses to connect until the Mac forgets
        // it too, which no app can do. Say so instead of retrying every few seconds.
        if (error as? CBError)?.code == .peerRemovedPairingInformation {
            ignoredPeripherals.ignore(peripheral.identifier.uuidString, at: Date(), for: BLEStandbyPolicy.stalePairingRetry)
            StalePairingNotice.report(deviceName: peripheral.name)
        }
        connectionStatus = .disconnected
        discoveredPeripheral = nil
        characteristics.removeAll()
        discoveredServices.removeAll()
        hasAttemptedAuth = false
        secure.reset()
        
        // Retry scanning after a delay
        if AppState.shared.isBLEAutoConnectEnabled && !isManuallyDisconnected {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                self.startScanning()
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        peripheral.delegate = nil
        connectionTimer?.invalidate()
        connectionTimer = nil
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        
        ForkLog.ble("Disconnected: \(error?.localizedDescription ?? "clean")")
        identityPending = false
        reportedIdentity = nil
        identityTimer?.invalidate()
        identityTimer = nil
        connectionStatus = .disconnected
        connectingDeviceUUID = nil
        discoveredPeripheral = nil
        connectedDeviceName = nil
        characteristics.removeAll()
        assemblers.removeAll()
        pendingWrites.removeAll()
        discoveredServices.removeAll()
        requestedServices.removeAll()
        hasAttemptedAuth = false
        secure.reset()
        
        DispatchQueue.main.async {
            if AppState.shared.device?.ipAddress == "Bluetooth LE" || AppState.shared.device?.ipAddress == "BLE" {
                AppState.shared.device = nil
            }
        }
        
        if AppState.shared.isBLEAutoConnectEnabled && !isManuallyDisconnected {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                self.startScanning()
            }
        }
    }
}

extension BLECentralManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            ForkLog.ble("Error discovering services: \(error.localizedDescription)")
            return
        }
        guard let rawServices = peripheral.services as NSArray? else { return }
        let validServices = rawServices.compactMap { $0 as? CBService }
        for service in validServices {
            if !requestedServices.contains(service.uuid) {
                requestedServices.insert(service.uuid)
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error = error {
            ForkLog.ble("Error discovering characteristics for \(service.uuid): \(error.localizedDescription)")
            return
        }
        guard let rawChars = service.characteristics as NSArray? else { return }
        let validChars = rawChars.compactMap { $0 as? CBCharacteristic }
        ForkLog.ble("Discovered \(validChars.count) characteristics for service \(service.uuid)")
        for char in validChars {
            characteristics[char.uuid] = char
            
            if char.properties.contains(.notify) && !char.isNotifying {
                ForkLog.ble("Subscribing to \(char.uuid)")
                peripheral.setNotifyValue(true, for: char)
            }
        }
        
        discoveredServices.insert(service.uuid)
        ForkLog.ble("Services discovered: \(discoveredServices.count)/\(expectedServiceCount)")
        
        // Attempt auth once after expected services are discovered and auth characteristic is ready
        if discoveredServices.count >= expectedServiceCount && !hasAttemptedAuth {
            if characteristics[BLEConstants.charAuthToken] != nil {
                hasAttemptedAuth = true
                ForkLog.ble("All services discovered, attempting authentication...")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.attemptAuthentication()
                }
            }
        }
    }
    
    /// Fork: starts the encrypted handshake (BLESecureChannel) instead of sending a fixed token
    /// that anyone nearby could record and replay.
    private func attemptAuthentication() {
        guard connectionStatus == .connected else { return }
        let paired = !(UserDefaults.standard.string(forKey: "bleAuthToken") ?? "").isEmpty
        guard paired, let key = WebSocketServer.shared.symmetricKey else {
            ForkLog.ble("Never paired over Wi-Fi, so there is no shared key; disconnecting")
            disconnect()
            return
        }
        ForkLog.ble("Starting encrypted handshake...")
        reportedIdentity = nil
        let hello = secure.begin(sharedKey: key)
        sendPackets(characteristicUUID: BLEConstants.charAuthToken, message: hello)
    }

    private func handleAuthFrame(_ frame: Data) {
        switch secure.receiveAuth(frame) {
        case .sendConfirm(let confirm):
            sendPackets(characteristicUUID: BLEConstants.charAuthToken, message: confirm)
        case .authenticated:
            didAuthenticate()
        case .failed:
            ForkLog.ble("Encrypted handshake failed: the phone has another key or an app without Bluetooth encryption")
            connectionStatus = .connected
            disconnect()
        case .ignored:
            break
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            ForkLog.ble("Error updating value for characteristic \(characteristic.uuid): \(error.localizedDescription)")
            return
        }
        resetWatchdog()
        guard let data = characteristic.value else { return }
        
        switch characteristic.uuid {
        case BLEConstants.charAuthResult:
            var assembler = assemblers[characteristic.uuid] ?? BLEMessageAssembler()
            let frame = assembler.accept(data)
            assemblers[characteristic.uuid] = assembler
            if let frame { handleAuthFrame(frame) }
        case BLEConstants.charBatteryLevel:
            guard isAuthenticated, let message = assembleAndOpen(uuid: characteristic.uuid, data: data), let first = message.first else { return }
            let level = Int(first)
            ForkLog.ble("Received Android Battery: \(level)%")
            DispatchQueue.main.async {
                if AppState.shared.status == nil {
                    AppState.shared.status = DeviceStatus(battery: DeviceStatus.Battery(level: level, isCharging: false), isPaired: true, music: nil)
                } else {
                    AppState.shared.status?.battery.level = level
                }
            }
        case BLEConstants.charMessageNotify:
            guard let message = assembleAndOpen(uuid: characteristic.uuid, data: data) else { return }
            if let identity = identityReport(in: message) {
                handleIdentity(identity)
                return
            }
            // Until the device has proven it is the main phone, nothing it sends is used.
            guard isAuthenticated else { return }
            DispatchQueue.main.async {
                WebSocketServer.shared.handleBluetoothMessage(message)
            }
        case BLEConstants.charNotificationData, BLEConstants.charMediaState, BLEConstants.charClipboardDataNotify, BLEConstants.charDeviceName, BLEConstants.charNotificationDismissNotify, BLEConstants.charMacControl:
            guard isAuthenticated else { return }
            handleChunkedUpdate(uuid: characteristic.uuid, data: data)
        default:
            break
        }
    }

    /// The encrypted handshake passed. Every paired device has the key, so the Mac waits for the
    /// device's id before it uses the link (BLEStandbyPolicy).
    private func didAuthenticate() {
        let expected = UserDefaults.standard.string(forKey: Self.mainDeviceIDKey)
        guard let expected, !expected.isEmpty else {
            confirmDevice()
            return
        }
        identityPending = true
        if let reported = reportedIdentity {
            evaluateIdentity(reported)
            return
        }
        ForkLog.ble("Handshake passed; waiting for the device's id")
        identityTimer?.invalidate()
        identityTimer = Timer.scheduledTimer(withTimeInterval: BLEStandbyPolicy.identityTimeout, repeats: false) { [weak self] _ in
            guard let self, self.identityPending else { return }
            ForkLog.ble("The device didn't say which device it is; disconnecting")
            self.drop(reason: "no device id", ignore: true)
        }
    }

    private func identityReport(in message: Data) -> String?? {
        guard let json = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              json["type"] as? String == BLEStandbyPolicy.identityType else { return nil }
        let fields = json["data"] as? [String: Any] ?? [:]
        return .some(BLEStandbyPolicy.reportedID(fields: fields))
    }

    private func handleIdentity(_ reported: String?) {
        guard !isAuthenticated else { return }
        reportedIdentity = .some(reported)
        if identityPending { evaluateIdentity(reported) }
    }

    private func evaluateIdentity(_ reported: String?) {
        let expected = UserDefaults.standard.string(forKey: Self.mainDeviceIDKey)
        switch BLEStandbyPolicy.verdict(expected: expected, reported: reported) {
        case .keep:
            identityPending = false
            identityTimer?.invalidate()
            identityTimer = nil
            if !isAuthenticated { confirmDevice() }
        case .drop:
            ForkLog.ble("Connected device isn't the main phone; disconnecting and skipping it for a while")
            identityPending = false
            // Fork: tell the device so it stops advertising for a while. A tablet changes its
            // Bluetooth address, so the Mac's own skip list alone can't keep it from coming back,
            // and each round blocks the Mac from finding the phone.
            if let notMain = try? JSONSerialization.data(withJSONObject: ["type": Self.notMainType, "data": [String: Any]()]) {
                sendSealed(characteristicUUID: BLEConstants.charMessageWrite, message: notMain)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.drop(reason: "not the main device", ignore: true)
            }
        }
    }

    /// Disconnects without counting as the user's choice, so auto-connect looks again. With
    /// `ignore`, this device is skipped for a while.
    func drop(reason: String, ignore: Bool) {
        ForkLog.ble("Dropping the Bluetooth link: \(reason)")
        identityPending = false
        reportedIdentity = nil
        identityTimer?.invalidate()
        identityTimer = nil
        guard let peripheral = discoveredPeripheral else {
            connectionStatus = .disconnected
            return
        }
        if ignore { ignoredPeripherals.ignore(peripheral.identifier.uuidString, at: Date()) }
        closeLink(peripheral, clearDelegate: false)
    }

    /// Fork: macOS may keep the radio link up after the app lets go (the system can be using it
    /// too), and then the phone never hears that the Mac left and keeps showing "connected". So
    /// an authenticated link first gets a sealed goodbye, and the connection is released a
    /// moment later so the goodbye can leave.
    private func closeLink(_ peripheral: CBPeripheral, clearDelegate: Bool) {
        let goodbye = try? JSONSerialization.data(withJSONObject: ["type": Self.goodbyeType, "data": [String: Any]()])
        if isAuthenticated, let goodbye, sendMessage(goodbye) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                if clearDelegate { peripheral.delegate = nil }
                self?.centralManager.cancelPeripheralConnection(peripheral)
            }
        } else {
            if clearDelegate { peripheral.delegate = nil }
            centralManager.cancelPeripheralConnection(peripheral)
        }
    }

    static let goodbyeType = "bleGoodbye"
    /// Fork: sent to a device that passed the handshake but isn't the main phone.
    static let notMainType = "bleNotMain"

    /// The device is the main phone (or no main phone is known yet): the link is usable.
    private func confirmDevice() {
        ForkLog.ble("Auth Success!")
        connectionStatus = .authenticated
        resetWatchdog()
        let rawName = discoveredPeripheral?.name
        let devName = AppState.getPreferredDeviceName(fallback: rawName)
        connectedDeviceName = devName
        
        let bleDeviceId = discoveredPeripheral?.identifier.uuidString ?? ""
        DispatchQueue.main.async {
            if AppState.shared.device == nil || AppState.shared.device?.isBLE == true {
                AppState.shared.device = Device(
                    name: devName,
                    ipAddress: "BLE",
                    port: 0,
                    version: "1.0",
                    adbPorts: [],
                    deviceId: bleDeviceId
                )
            }
        }
        
        // Immediately notify Android of Mac status
        WebSocketServer.shared.sendMacStatusOverBLE()
        
        // Also trigger a status update (which includes current media info)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MacInfoSyncManager.shared.forceRefresh()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            ForkLog.ble("Error writing value to characteristic \(characteristic.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            ForkLog.ble("Error updating notification state for characteristic \(characteristic.uuid): \(error.localizedDescription)")
        } else {
            ForkLog.ble("Notification state updated for \(characteristic.uuid): \(characteristic.isNotifying)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            ForkLog.ble("Error discovering descriptors for \(characteristic.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: Error?) {
        if let error = error {
            ForkLog.ble("Error updating value for descriptor \(descriptor.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor descriptor: CBDescriptor, error: Error?) {
        if let error = error {
            ForkLog.ble("Error writing value for descriptor \(descriptor.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        drainPendingWrites()
    }
    
    /// Fork: the phone changed its list of services (Android does this when any app adds or
    /// removes one, and when the phone rebuilds its server). The characteristics held for those
    /// services stop working, so messages were lost both ways while the link still looked
    /// connected. Here the services are found again and subscribed to again. The encrypted
    /// session stays as it is, so there is no second handshake.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        let ours = Set(BLEConstants.allServices)
        let changed = Set(invalidatedServices.map(\.uuid)).intersection(ours)
        ForkLog.ble("Services invalidated: \(invalidatedServices.map { $0.uuid.uuidString })")
        guard !changed.isEmpty, peripheral === discoveredPeripheral, peripheral.state == .connected else { return }
        characteristics = characteristics.filter { _, char in
            guard let service = char.service else { return false }
            return !changed.contains(service.uuid)
        }
        requestedServices.subtract(changed)
        discoveredServices.subtract(changed)
        ForkLog.ble("Finding changed services again: \(changed.map(\.uuidString))")
        peripheral.discoverServices(Array(changed))
    }
    
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if let error = error {
            // Fork: a failed signal read is not a dead link. Some Macs refuse every read
            // ("Operation is not supported"), and the walk-away lock reads it all the time, so
            // treating a failure as dead dropped a freshly connected phone. A dead link is caught
            // by the heartbeat watchdog instead (40 s after wake, 120 s otherwise).
            if !loggedRSSIFailure {
                loggedRSSIFailure = true
                ForkLog.ble("Signal strength can't be read on this link (\(error.localizedDescription)); keeping the link, the heartbeat decides")
            }
            return
        }
        WalkAwayLock.shared.record(rssi: RSSI.intValue)
    }

    /// Asks for the connected phone's signal strength; the answer goes to the walk-away lock.
    /// Only for an authenticated phone, so a nearby stranger can't keep the Mac unlocked or lock it.
    func readSignalStrength() {
        guard connectionStatus == .authenticated, let peripheral = discoveredPeripheral, peripheral.state == .connected else { return }
        peripheral.readRSSI()
    }
    
    /// Puts packets back together and opens the sealed message. Nil until a whole message has
    /// arrived, and for anything that isn't sealed for this connection (dropped, never trusted).
    private func assembleAndOpen(uuid: CBUUID, data: Data) -> Data? {
        var assembler = assemblers[uuid] ?? BLEMessageAssembler()
        let frame = assembler.accept(data)
        assemblers[uuid] = assembler
        guard let frame else { return nil }
        guard let message = secure.open(frame, channel: uuid.uuidString) else {
            ForkLog.ble("Dropped a message on \(uuid) that isn't sealed for this connection")
            return nil
        }
        return message
    }

    private func handleChunkedUpdate(uuid: CBUUID, data: Data) {
        guard let message = assembleAndOpen(uuid: uuid, data: data),
              let completePayload = String(data: message, encoding: .utf8) else { return }
        ForkLog.ble("Received complete chunked payload for \(uuid)")

        // Route to BLETransportBridge
        BLETransportBridge.shared.handleIncoming(uuid: uuid, payload: completePayload)
    }
}
