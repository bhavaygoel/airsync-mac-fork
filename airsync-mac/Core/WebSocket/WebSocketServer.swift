//
//  WebSocketServer.swift
//  airsync-mac
//
//  Created by Sameera Sandakelum on 2025-07-28.
//

import Foundation
import Swifter
import CryptoKit
import UserNotifications
import Combine
import Network

class WebSocketServer: ObservableObject {
    static let shared = WebSocketServer()
    
    internal var server = HttpServer()
    /// Connections whose device has proven it holds the pairing key.
    internal var activeSessions: [WebSocketSession] = []
    /// Fork: the encryption of every open connection, secured or not. Guarded by `lock`.
    internal var secureLinks: [ObjectIdentifier: WiFiSecureLink] = [:]
    /// Fork: sockets Swifter still reads from. Guarded by `lock`.
    internal var openSockets: Set<ObjectIdentifier> = []
    internal var primarySessionID: ObjectIdentifier?
    internal var pingTimer: Timer?
    internal let pingInterval: TimeInterval = 4.5
    internal var lastActivity: [ObjectIdentifier: Date] = [:]
    internal let activityTimeout: TimeInterval = 20.0
    
    /// Numeric IP of the connected phone's WebSocket session (the real socket peer, not the IP the
    /// phone reports about itself, which can be a VPN address).
    func primaryPeerHost() -> String? {
        lock.lock()
        // Fail closed: without a primary session there is no trustworthy phone address.
        let session = activeSessions.first { ObjectIdentifier($0) == primarySessionID }
        lock.unlock()
        // Swifter's peername() uses a 16-byte sockaddr, too small for the IPv6 (IPv4-mapped) peers
        // of our dual-stack listener, so read the descriptor and use sockaddr_storage instead.
        guard let session, let fd = Self.fileDescriptor(of: session) else { return nil }
        var storage = sockaddr_storage()
        var len = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let ok = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &len) == 0 }
        }
        guard ok else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let rc = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            }
        }
        return rc == 0 ? String(cString: host) : nil
    }

    /// Swifter keeps a socket's descriptor to itself.
    internal static func fileDescriptor(of session: WebSocketSession) -> Int32? {
        Mirror(reflecting: session.socket).children
            .first(where: { $0.label == "socketFileDescriptor" })?.value as? Int32
    }

    @Published var symmetricKey: SymmetricKey?
    private let pairingKeyStore = PairingKeyStore.forThisMac(generate: newPairingKey)
    @Published var localPort: UInt16?
    @Published var localIPAddress: String?
    @Published var connectedDevice: Device?
    @Published var notifications: [Notification] = []
    @Published var deviceStatus: DeviceStatus?

    internal var lastKnownIP: String?
    internal var isRestarting: Bool = false
    // Recovery state: start() retries on its own until a listener is up, and wake / network-return
    // restart a server that no longer has a usable socket
    internal var shouldRun = false
    internal var startRetryCount = 0
    internal var startRetryWorkItem: DispatchWorkItem?
    internal var networkWasDown = false
    internal var wakeObserver: NSObjectProtocol?
    /// Fork: finds a Wi-Fi device the app still shows after its session is gone (Recovery).
    internal var orphanCheckTimer: Timer?
    internal var orphanStrikes = 0
    internal var networkMonitorTimer: Timer?
    internal var networkPathMonitor: NWPathMonitor?
    internal let networkMonitorQueue = DispatchQueue(label: "com.airsync.networkmonitor", qos: .utility)
    internal let networkCheckInterval: TimeInterval = 10.0
    internal let lock = NSRecursiveLock()
    private let jsonDecoder = JSONDecoder()
    
    internal var servers: [String: HttpServer] = [:]
    internal var isListeningOnAll = false

    /// Every device that finished its handshake: the primary and any clipboard peers.
    @Published var connectedDevices: [ConnectedDevice] = []
    /// Multi-device routing: handshakes, clipboard sync and peers. Set once in `init`.
    private(set) var peerHub: PeerHub!

    internal var lastKnownAdapters: [(name: String, address: String)] = []
    internal var lastLoggedSelectedAdapter: (name: String, address: String)? = nil

    init() {
        loadPairingKey()
        peerHub = makePeerHub()
        setupWebSocket(for: server)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let err = error {
                print("[websocket] Notification auth error: \(err)")
            } else {
                print("[websocket] Notification permission granted: \(granted)")
            }
        }
    }

    /// Starts the WebSocket server on the specified port.
    /// Handles binding to a specific network adapter or all available interfaces if "auto" is selected.
    func start(port: UInt16 = Defaults.serverPort) {
        lock.lock()
        shouldRun = true
        lock.unlock()
        observeWakeIfNeeded()
        startOrphanCheckIfNeeded()

        DispatchQueue.main.async {
            AppState.shared.webSocketStatus = .starting
        }

        let adapterName = AppState.shared.selectedNetworkAdapterName
        let adapters = getAvailableNetworkAdapters()
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            do {
                guard port > 0 && port <= 65_535 else {
                    let msg = "[websocket] Invalid port \(port)."
                    DispatchQueue.main.async { AppState.shared.webSocketStatus = .failed(error: msg) }
                    return
                }

                self.lock.lock()
                self.stopAllServers()
                
                if let specificAdapter = adapterName {
                    self.isListeningOnAll = false
                    let server = HttpServer()
                    self.setupWebSocket(for: server)
                    try server.start(in_port_t(port))
                    self.servers[specificAdapter] = server
                    self.noteStartSucceeded()
                    
                    let ip = self.getLocalIPAddress(adapterName: specificAdapter)
                    DispatchQueue.main.async {
                        self.localPort = port
                        self.localIPAddress = ip
                        AppState.shared.webSocketStatus = .started(port: port, ip: ip)
                        self.lastKnownIP = ip
                    }
                    print("[websocket] WebSocket server started at ws://\(ip ?? "unknown"):\(port)/socket on \(specificAdapter)")
                } else {
                    self.isListeningOnAll = true
                    var startedAny = false
                    for adapter in adapters {
                        do {
                            let server = HttpServer()
                            self.setupWebSocket(for: server)
                            if !startedAny {
                                try server.start(in_port_t(port))
                                self.servers["any"] = server
                                startedAny = true
                            }
                        } catch {
                            print("[websocket] Failed to start on \(adapter.name): \(error)")
                        }
                    }
                    
                    if !startedAny {
                        // No adapter is up yet (boot, wake, Wi-Fi toggle): keep trying instead of
                        // staying on "starting" forever
                        print("[websocket] No listener could be started, will retry")
                        self.scheduleStartRetry(port: port)
                    }

                    if startedAny {
                        self.noteStartSucceeded()
                        let ipList = self.getLocalIPAddress(adapterName: nil)
                        DispatchQueue.main.async {
                            self.localPort = port
                            self.localIPAddress = "Multiple"
                            AppState.shared.webSocketStatus = .started(port: port, ip: "Multiple")
                            self.lastKnownIP = ipList
                        }
                        print("[websocket] WebSocket server started on all available adapters at port \(port)")
                    }
                }
                self.lock.unlock()

                self.startNetworkMonitoring()
            } catch {
                self.lock.unlock()
                DispatchQueue.main.async { AppState.shared.webSocketStatus = .failed(error: "\(error)") }
                print("[websocket] Failed to start: \(error), will retry")
                self.scheduleStartRetry(port: port)
                self.startNetworkMonitoring()
            }
        }
    }

    internal func stopAllServers() {
        for (_, server) in servers {
            server.stop()
        }
        servers.removeAll()
    }

    func stop() {
        lock.lock()
        // Fork: a restart drops every session without the usual disconnect callback, so a device
        // shown over Wi-Fi would stay on screen ("Looking for…") with nothing behind it.
        let hadPrimary = primarySessionID != nil
        shouldRun = false
        startRetryWorkItem?.cancel()
        startRetryWorkItem = nil
        startRetryCount = 0
        stopAllServers()
        let hadSessions = !activeSessions.isEmpty
        activeSessions.removeAll()
        secureLinks.removeAll()
        openSockets.removeAll() // Swifter closed them in stopAllServers
        primarySessionID = nil
        stopPing()
        lock.unlock()
        if hadSessions { MacRemoteManager.shared.stopVolumeMonitoring() }
        peerHub.reset()
        DispatchQueue.main.async { AppState.shared.webSocketStatus = .stopped }
        stopNetworkMonitoring()
        if hadPrimary { clearDeviceWithoutSession(reason: "server stopped") }
    }

    /// Configures WebSocket routes and event callbacks.
    /// Handles message decryption before passing payload to the message router.
    private func setupWebSocket(for server: HttpServer) {
        server["/socket"] = websocket(
            text: { [weak self] session, text in
                guard let self = self else { return }
                // Fork: only messages sealed for this connection are read (WebSocketServer+Secure);
                // upstream read the raw text without a key.
                guard let data = self.openFrame(text, from: session) else { return }

                self.lock.lock()
                self.lastActivity[ObjectIdentifier(session)] = Date()
                self.lock.unlock()
                DispatchQueue.main.async {
                    if AppState.shared.isConnectionWeak {
                        AppState.shared.isConnectionWeak = false
                    }
                }

                do {
                    let message = try self.jsonDecoder.decode(Message.self, from: data)
                    if message.type == .pong { return }
                    if message.type == .status {
                        // Pong / keepalive check
                        if let dict = message.data.value as? [String: Any],
                           (dict["type"] as? String) == "pong" {
                            return
                        }
                    }

                    DispatchQueue.main.async { self.handleMessage(message, session: session) }
                } catch {
                    print("[websocket] JSON decode failed: \(error)")
                }
            },
            connected: { [weak self] session in
                self?.socketOpened(session)
            },
            disconnected: { [weak self] session in
                self?.socketClosed(session)
            }
        )
    }

    /// Fork: the device finished the secure handshake, so the connection becomes a session
    /// (upstream did this as soon as a socket opened).
    internal func sessionSecured(_ session: WebSocketSession) {
        let sessionId = ObjectIdentifier(session)
        lock.lock()
        lastActivity[sessionId] = Date()
        activeSessions.append(session)
        let sessionCount = activeSessions.count
        if primarySessionID == nil {
            primarySessionID = sessionId
        }
        lock.unlock()
        print("[websocket] Session \(sessionId) connected and secured.")

        if sessionCount == 1 {
            MacRemoteManager.shared.startVolumeMonitoring()
            startPing()
        }
    }

    private func socketClosed(_ session: WebSocketSession) {
        let sessionId = ObjectIdentifier(session)
        lock.lock()
        secureLinks.removeValue(forKey: sessionId)
        openSockets.remove(sessionId)
        // Fork: a socket that never finished the handshake was no session; nothing depends on it.
        guard activeSessions.contains(where: { $0 === session }) else {
            lock.unlock()
            return
        }
        activeSessions.removeAll(where: { $0 === session })
        let sessionCount = activeSessions.count
        let wasPrimary = (sessionId == primarySessionID)
        if wasPrimary { primarySessionID = nil }
        lastActivity.removeValue(forKey: sessionId)
        lock.unlock()
        peerHub.sessionClosed(SessionID(session))

        if sessionCount == 0 {
            MacRemoteManager.shared.stopVolumeMonitoring()
            stopPing()
        }

        if wasPrimary {
            DispatchQueue.main.async {
                AppState.shared.disconnectDevice(manual: false)
                ADBConnector.disconnectADB()
                AppState.shared.adbConnected = false
                // Guard against cascading restarts from multiple disconnected callbacks
                self.restartServer()
            }
        }
    }

    // MARK: - Crypto Helpers
    
    /// Fork: the key is in the Keychain, which may refuse (PairingKeyStore). Then there is no key
    /// until the user allows it; a new one would mean pairing every device again.
    private func loadPairingKey() {
        switch pairingKeyStore.load() {
        case .key(let key):
            symmetricKey = SymmetricKey(data: key)
        case .denied:
            // Not now: this runs while the shared server is being created, and an alert lets
            // other code run that needs it.
            DispatchQueue.main.async {
                if PairingKeyAlert.shouldTryAgain() { self.loadPairingKey() }
            }
        }
    }

    func resetSymmetricKey() {
        symmetricKey = SymmetricKey(data: pairingKeyStore.replace())
        // Fork: open connections have keys of their own, so end them; every device has to pair
        // again. Pairing over Wi-Fi turns Bluetooth back on.
        endAllConnections()
        restartServer()
        BLECentralManager.shared.disconnect()
    }

    func getSymmetricKeyBase64() -> String? {
        guard let key = symmetricKey else { return nil }
        return key.withUnsafeBytes { Data($0).base64EncodedString() }
    }

    func setEncryptionKey(base64Key: String) {
        if let data = Data(base64Encoded: base64Key) {
            symmetricKey = SymmetricKey(data: data)
        }
    }
    
    func wakeUpLastConnectedDevice() {
        QuickConnectManager.shared.wakeUpLastConnectedDevice()
    }

    // MARK: - Restart Helper

    /// Single entry-point for all server restart logic.
    /// Guarded by `isRestarting` to prevent cascading calls from multiple
    /// simultaneous `disconnected` callbacks or stale-ping handlers.
    /// Waits 1.5 s before restarting so any remaining callbacks finish first,
    /// then re-broadcasts presence so Android can rediscover the Mac.
    func restartServer() {
        self.lock.lock()
        guard !isRestarting else {
            self.lock.unlock()
            print("[websocket] Restart already in progress – skipping duplicate request")
            return
        }
        isRestarting = true
        let port = self.localPort ?? Defaults.serverPort
        self.lock.unlock()

        print("[websocket] Scheduling server restart in 1.5 s…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.stop()
            self.start(port: port)

            // Re-announce presence immediately after restart so Android can find us
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                DiscoveryManager.shared.broadcastBurst()
                self.lock.lock()
                self.isRestarting = false
                self.lock.unlock()
                print("[websocket] Server restart complete. Presence re-broadcast sent.")
            }
        }
    }
}
