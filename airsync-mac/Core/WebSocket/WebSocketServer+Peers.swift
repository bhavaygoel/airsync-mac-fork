//
//  WebSocketServer+Peers.swift
//  airsync-mac
//
//  Connects PeerHub (platform-neutral, in Core/Peers) to the WebSocket server and the app.
//  Each adapter does one job so PeerHub depends only on small interfaces.
//

import Foundation

extension WebSocketServer {
    func makePeerHub() -> PeerHub {
        let hub = PeerHub(
            transport: WebSocketPeerTransport(server: self),
            primary: WebSocketPrimarySessionController(server: self),
            mainDevice: StoredMainDevicePreference(),
            replyProvider: MacInfoHandshakeReplyProvider(server: self),
            clipboardSink: AppStateClipboardSink(),
            logger: ConsolePeerLogger(),
            isLocalAddress: { [weak self] address in
                // A tunnel such as WireGuard can use a 10.x address, which looks local; the Mac's
                // own tunnel addresses tell them apart.
                guard NetworkAddressClassifier.isLocal(address) else { return false }
                return self?.connectionRoute(forTargetAddress: address)?.isLocal ?? true
            },
            routeOf: { [weak self] address in self?.connectionRoute(forTargetAddress: address) }
        )
        hub.observer = ConnectedDevicesPublisher(server: self)
        hub.commandHandler = FindMyMacService.shared
        hub.imageSink = AppStateClipboardImageSink()
        hub.peerNotificationSink = PeerNotificationPresenter(server: self)
        return hub
    }

    /// Called by `ConnectedDevicesPublisher` on the main queue.
    func publishConnectedDevices(_ devices: [ConnectedDevice]) {
        connectedDevices = devices
        LowBatteryAlertService.shared.devicesChanged(devices)
    }

    /// Makes a connected clipboard peer the main device (from the device list in the menu bar).
    func makeMainDevice(_ session: SessionID) {
        guard connectedDevices.contains(where: { $0.session == session && $0.role == .peer }) else { return }
        peerHub.makePrimary(session)
    }

    /// Asks a clipboard peer to disconnect (from the device list in the menu bar).
    func disconnectPeer(_ session: SessionID) {
        peerHub.disconnectPeer(session)
    }
}

/// Sends PeerHub's messages over the WebSocket session they are addressed to, encrypted.
final class WebSocketPeerTransport: PeerTransport {
    private weak var server: WebSocketServer?

    init(server: WebSocketServer) {
        self.server = server
    }

    func send(_ message: Data, to session: SessionID) -> Bool {
        server?.sendData(message, toSession: session) ?? false
    }

    func close(_ session: SessionID) {
        server?.closeSession(session)
    }
}

/// The primary session stays owned by WebSocketServer, which the rest of the app reads.
final class WebSocketPrimarySessionController: PrimarySessionController {
    private weak var server: WebSocketServer?

    init(server: WebSocketServer) {
        self.server = server
    }

    var primarySession: SessionID? {
        guard let server else { return nil }
        server.lock.lock()
        defer { server.lock.unlock() }
        return server.primarySessionID.map { SessionID($0) }
    }

    func adoptPrimary(_ session: SessionID, handshake fields: [String: Any]) {
        guard let server else { return }
        server.lock.lock()
        server.primarySessionID = session.objectIdentifier
        server.lock.unlock()
        server.applyPrimaryHandshake(fields)
    }

    func primaryWillChange() {
        AppState.shared.mainDeviceWillChange()
    }
}

/// The device picked with "Make main device". Until the user picks one, the last phone that was
/// the main device, so a tablet that reconnects first after an outage hands the role back.
final class StoredMainDevicePreference: MainDevicePreference {
    private static let key = "mainDeviceID"

    var preferredDeviceID: String? {
        get {
            let defaults = UserDefaults.standard
            return defaults.string(forKey: Self.key) ?? defaults.string(forKey: BLECentralManager.mainDeviceIDKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.key) }
    }
}

final class MacInfoHandshakeReplyProvider: HandshakeReplyProvider {
    private weak var server: WebSocketServer?

    init(server: WebSocketServer) {
        self.server = server
    }

    func handshakeReply() -> Data? {
        server?.macInfoMessageData()
    }
}

/// Writes clips from any device to the Mac pasteboard through AppState, which already handles
/// sensitive clips (host-only, concealed markers, 90-second wipe, no notification).
final class AppStateClipboardSink: ClipboardSink {
    func applyClipboard(_ payload: ClipboardPayload, from device: DeviceDescriptor) {
        AppState.shared.updateClipboardFromAndroid(payload.text, sensitive: payload.sensitive, sourceName: device.name)
    }
}

final class ConsolePeerLogger: PeerLogger {
    func log(_ message: String) {
        print(message)
    }
}

/// Moves device-list changes to the main queue for SwiftUI.
final class ConnectedDevicesPublisher: ConnectedDevicesObserver {
    private weak var server: WebSocketServer?

    init(server: WebSocketServer) {
        self.server = server
    }

    func connectedDevicesDidChange(_ devices: [ConnectedDevice]) {
        let server = self.server
        DispatchQueue.main.async {
            server?.publishConnectedDevices(devices)
        }
    }
}
