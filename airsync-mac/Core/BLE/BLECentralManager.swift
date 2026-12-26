import Foundation
import CoreBluetooth
import Combine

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
    private var wifiStabilityTimer: Timer?
    
    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: nil)
        DispatchQueue.main.async { [weak self] in
            self?.setupWifiStabilityObserver()
        }
    }
    
    private func setupWifiStabilityObserver() {
        AppState.shared.$device
            .receive(on: DispatchQueue.main)
            .sink { [weak self] device in
                guard let self = self else { return }
                let isWifiConnected = device != nil && device?.ipAddress != "BLE" && device?.ipAddress != "Bluetooth LE"
                
                if isWifiConnected {
                    if self.isConnected && self.wifiStabilityTimer == nil {
                        print("[BLE] Wi-Fi device connected (\(device?.name ?? "")). Starting 5s stability timer before disconnecting BLE...")
                        self.wifiStabilityTimer?.invalidate()
                        self.wifiStabilityTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
                            guard let self = self else { return }
                            self.wifiStabilityTimer = nil
                            let currentDevice = AppState.shared.device
                            let isStillWifiConnected = currentDevice != nil && currentDevice?.ipAddress != "BLE" && currentDevice?.ipAddress != "Bluetooth LE"
                            if isStillWifiConnected && self.isConnected {
                                print("[BLE] Wi-Fi connection is stable after 5s. Disconnecting redundant BLE connection.")
                                self.disconnect()
                            } else {
                                print("[BLE] Wi-Fi connection was lost before 5s stability check. Keeping BLE active.")
                            }
                        }
                    }
                } else {
                    if self.wifiStabilityTimer != nil {
                        print("[BLE] Wi-Fi disconnected during stability timer. Cancelling BLE disconnect.")
                        self.wifiStabilityTimer?.invalidate()
                        self.wifiStabilityTimer = nil
                    }
                }
            }
            .store(in: &cancellables)
    }
    
    func startScanning() {
        guard centralManager.state == .poweredOn else { return }
        
        let isRegularConnection = AppState.shared.device?.ipAddress != nil && AppState.shared.device?.ipAddress != "BLE" && AppState.shared.device?.ipAddress != "Bluetooth LE"
        guard !isRegularConnection else {
            print("[BLE] Skip scan: Regular connection is active.")
            return
        }
        
        print("[BLE] Starting scan...")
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
            peripheral.delegate = nil
            centralManager.cancelPeripheralConnection(peripheral)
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
            print("[BLE] Not sent on \(characteristicUUID): the link isn't encrypted yet")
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
            if !message.isEmpty { print("[BLE] Message too large for Bluetooth, not sent (\(message.count) bytes)") }
            return
        }
        guard char.properties.contains(.writeWithoutResponse) else {
            // CoreBluetooth queues writes with response and sends them in order
            packets.forEach { peripheral.writeValue($0, for: char, type: .withResponse) }
            return
        }
        guard pendingWrites.count + packets.count <= Self.maxPendingWrites else {
            print("[BLE] Send queue full, message dropped")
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
            print("[BLE] Cannot connect manually: Devices have never been paired via QR/Wi-Fi before.")
            return
        }
        
        guard connectionStatus == .disconnected || connectionStatus == .scanning else {
            print("[BLE] Already connecting or connected (status: \(connectionStatus))")
            return
        }
        
        guard let record = discoveredPeripherals[uuidStr] else { return }
        let peripheral = record.peripheral
        print("[BLE] Manual connection requested for \(peripheral.name ?? "Unknown")")
        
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
            print("[BLE] Manual connection timed out, cancelling...")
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
    
    private func resetWatchdog() {
        DispatchQueue.main.async { [weak self] in
            self?.watchdogTimer?.invalidate()
            self?.watchdogTimer = Timer.scheduledTimer(withTimeInterval: 120.0, repeats: false) { [weak self] _ in
                print("[BLE] Heartbeat timeout (120s), disconnecting...")
                self?.disconnect()
            }
        }
    }
}

extension BLECentralManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if AppState.shared.isBLEEnabled {
                print("[BLE] Bluetooth powered on, starting scan")
                startScanning()
            }
        } else {
            print("[BLE] Bluetooth state changed: \(central.state.rawValue)")
            connectionStatus = .disconnected
        }
    }
    
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "Unknown"
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let uuidStr = peripheral.identifier.uuidString
        let isNewDevice = discoveredPeripherals[uuidStr] == nil
        if isNewDevice {
            print("[BLE] Discovered \(name) with RSSI: \(RSSI), Services: \(serviceUUIDs.map { $0.uuidString }.joined(separator: ", "))")
        }
        
        DispatchQueue.main.async {
            self.discoveredPeripherals[uuidStr] = BLEDiscoveryRecord(peripheral: peripheral, lastSeen: Date())
        }
        
        // Auto connect if enabled and not manually disconnected
        if AppState.shared.isBLEAutoConnectEnabled && !isManuallyDisconnected {
            guard connectionStatus == .disconnected || connectionStatus == .scanning else { return }
            guard discoveredPeripheral == nil else { return }

            let isWifiConnected = AppState.shared.device != nil && AppState.shared.device?.ipAddress != "BLE" && AppState.shared.device?.ipAddress != "Bluetooth LE"
            if isWifiConnected {
                print("[BLE] Regular Wi-Fi connection is active — skipping auto-connect to BLE")
                return
            }
            
            let token = UserDefaults.standard.string(forKey: "bleAuthToken") ?? ""
            if token.isEmpty {
                return
            }
            
            discoveredPeripheral = peripheral
            centralManager.stopScan()
            scanTimer?.invalidate()
            scanTimer = nil
            
            print("[BLE] Attempting auto-connect to \(name)...")
            centralManager.connect(peripheral, options: [
                CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
            ])
            
            // CoreBluetooth connect() has no timeout — it can hang forever with stale pairing data.
            connectionTimer?.invalidate()
            connectionTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                print("[BLE] Connection timed out, cancelling and retrying...")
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
        print("[BLE] Connected to \(name), Max Write Length: \(maxWrite)")
        connectionStatus = .connected
        peripheral.delegate = self
        peripheral.discoverServices([BLEConstants.serviceSystem, BLEConstants.serviceNotifications, BLEConstants.serviceMedia, BLEConstants.serviceClipboard])
        
        resetWatchdog()
    }
    
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        peripheral.delegate = nil
        connectionTimer?.invalidate()
        connectionTimer = nil
        connectingDeviceUUID = nil
        print("[BLE] Failed to connect: \(error?.localizedDescription ?? "Unknown error")")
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
        
        print("[BLE] Disconnected: \(error?.localizedDescription ?? "clean")")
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
            print("[BLE] Error discovering services: \(error.localizedDescription)")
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
            print("[BLE] Error discovering characteristics for \(service.uuid): \(error.localizedDescription)")
            return
        }
        guard let rawChars = service.characteristics as NSArray? else { return }
        let validChars = rawChars.compactMap { $0 as? CBCharacteristic }
        print("[BLE] Discovered \(validChars.count) characteristics for service \(service.uuid)")
        for char in validChars {
            characteristics[char.uuid] = char
            
            if char.properties.contains(.notify) && !char.isNotifying {
                print("[BLE] Subscribing to \(char.uuid)")
                peripheral.setNotifyValue(true, for: char)
            }
        }
        
        discoveredServices.insert(service.uuid)
        print("[BLE] Services discovered: \(discoveredServices.count)/\(expectedServiceCount)")
        
        // Attempt auth once after expected services are discovered and auth characteristic is ready
        if discoveredServices.count >= expectedServiceCount && !hasAttemptedAuth {
            if characteristics[BLEConstants.charAuthToken] != nil {
                hasAttemptedAuth = true
                print("[BLE] All services discovered, attempting authentication...")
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
            print("[BLE] Never paired over Wi-Fi, so there is no shared key; disconnecting")
            disconnect()
            return
        }
        print("[BLE] Starting encrypted handshake...")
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
            print("[BLE] Encrypted handshake failed: the phone has another key or an app without Bluetooth encryption")
            connectionStatus = .connected
            disconnect()
        case .ignored:
            break
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            print("[BLE] Error updating value for characteristic \(characteristic.uuid): \(error.localizedDescription)")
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
            guard let message = assembleAndOpen(uuid: characteristic.uuid, data: data), let first = message.first else { return }
            let level = Int(first)
            print("[BLE] Received Android Battery: \(level)%")
            DispatchQueue.main.async {
                if AppState.shared.status == nil {
                    AppState.shared.status = DeviceStatus(battery: DeviceStatus.Battery(level: level, isCharging: false), isPaired: true, music: nil)
                } else {
                    AppState.shared.status?.battery.level = level
                }
            }
        case BLEConstants.charMessageNotify:
            guard let message = assembleAndOpen(uuid: characteristic.uuid, data: data) else { return }
            DispatchQueue.main.async {
                WebSocketServer.shared.handleBluetoothMessage(message)
            }
        case BLEConstants.charNotificationData, BLEConstants.charMediaState, BLEConstants.charClipboardDataNotify, BLEConstants.charDeviceName, BLEConstants.charNotificationDismissNotify, BLEConstants.charMacControl:
            handleChunkedUpdate(uuid: characteristic.uuid, data: data)
        default:
            break
        }
    }

    private func didAuthenticate() {
        print("[BLE] Auth Success!")
        connectionStatus = .authenticated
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
            print("[BLE] Error writing value to characteristic \(characteristic.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            print("[BLE] Error updating notification state for characteristic \(characteristic.uuid): \(error.localizedDescription)")
        } else {
            print("[BLE] Notification state updated for \(characteristic.uuid): \(characteristic.isNotifying)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            print("[BLE] Error discovering descriptors for \(characteristic.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: Error?) {
        if let error = error {
            print("[BLE] Error updating value for descriptor \(descriptor.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor descriptor: CBDescriptor, error: Error?) {
        if let error = error {
            print("[BLE] Error writing value for descriptor \(descriptor.uuid): \(error.localizedDescription)")
        }
    }
    
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        drainPendingWrites()
    }
    
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        print("[BLE] Services invalidated: \(invalidatedServices.map { $0.uuid.uuidString })")
    }
    
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if let error = error {
            print("[BLE] Error reading RSSI: \(error.localizedDescription)")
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
            print("[BLE] Dropped a message on \(uuid) that isn't sealed for this connection")
            return nil
        }
        return message
    }

    private func handleChunkedUpdate(uuid: CBUUID, data: Data) {
        guard let message = assembleAndOpen(uuid: uuid, data: data),
              let completePayload = String(data: message, encoding: .utf8) else { return }
        print("[BLE] Received complete chunked payload for \(uuid)")

        // Route to BLETransportBridge
        BLETransportBridge.shared.handleIncoming(uuid: uuid, payload: completePayload)
    }
}
