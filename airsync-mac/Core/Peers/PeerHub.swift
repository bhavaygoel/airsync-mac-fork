//
//  PeerHub.swift
//  airsync-mac
//
//  Lets more than one device connect to this Mac at once. The first device stays the primary
//  and keeps every existing feature; any other device joins as a clipboard peer. Clips copied on
//  one device reach the Mac and every other device, with the Mac as the hub.
//

import Foundation

final class PeerHub {
    enum RouteResult: Equatable {
        /// The hub handled the message.
        case handled
        /// The sender may not send this type; the message was dropped.
        case dropped
        /// A message from the primary that the app's existing handlers should process.
        case passToPrimaryHandlers
    }

    private let registry: DeviceRegistry
    private let echoGuard: ClipboardEchoGuard
    private let transport: PeerTransport
    private let primary: PrimarySessionController
    private let mainDevice: MainDevicePreference
    private let replyProvider: HandshakeReplyProvider
    private let clipboardSink: ClipboardSink
    private let logger: PeerLogger
    private let isLocalAddress: (String) -> Bool
    private let routeOf: (String) -> ConnectionRoute?
    private let now: () -> Date
    /// Each session's last handshake, so a peer can become the main device later.
    private var handshakes: [SessionID: [String: Any]] = [:]
    private let handshakesLock = NSLock()
    /// Held strongly: the observer is a small adapter that nothing else owns.
    var observer: ConnectedDevicesObserver?
    /// Carries out commands from devices (for example "find my Mac"). Without one they are ignored.
    var commandHandler: DeviceCommandHandler?
    /// Shows peers' notifications. Without one they are dropped.
    var peerNotificationSink: PeerNotificationSink?
    /// Writes images from devices to the Mac clipboard. Without one, images are only relayed.
    var imageSink: ClipboardImageSink?

    init(
        registry: DeviceRegistry = DeviceRegistry(),
        echoGuard: ClipboardEchoGuard = ClipboardEchoGuard(),
        transport: PeerTransport,
        primary: PrimarySessionController,
        mainDevice: MainDevicePreference,
        replyProvider: HandshakeReplyProvider,
        clipboardSink: ClipboardSink,
        logger: PeerLogger,
        isLocalAddress: @escaping (String) -> Bool,
        routeOf: @escaping (String) -> ConnectionRoute? = { _ in nil },
        now: @escaping () -> Date = Date.init
    ) {
        self.registry = registry
        self.echoGuard = echoGuard
        self.transport = transport
        self.primary = primary
        self.mainDevice = mainDevice
        self.replyProvider = replyProvider
        self.clipboardSink = clipboardSink
        self.logger = logger
        self.isLocalAddress = isLocalAddress
        self.routeOf = routeOf
        self.now = now
    }

    // MARK: - Incoming

    /// Entry point for every decrypted message from a session.
    func route(type: String, fields: [String: Any], from session: SessionID) -> RouteResult {
        let sender = senderKind(of: session)
        guard PeerMessagePolicy.accepts(type, from: sender) else {
            logger.log("[peers] Dropped \(type) from \(sender) \(session)")
            return .dropped
        }

        switch type {
        case PeerMessagePolicy.handshakeType:
            handleHandshake(fields, from: session)
            return .handled
        case ClipboardMessageCodec.messageType:
            handleClipboard(fields, from: session)
            return .handled
        case ClipboardImageCodec.messageType:
            handleClipboardImage(fields, from: session)
            return .handled
        case PeerMessagePolicy.statusType:
            recordBattery(fields, from: session)
            // The primary's full status (media, pairing) still goes to the existing handler.
            return sender == .primary ? .passToPrimaryHandlers : .handled
        case let commandType where DeviceCommand.types.contains(commandType):
            handleCommand(type: commandType, fields: fields, from: session)
            return .handled
        case let notificationType where sender == .peer && PeerMessagePolicy.peerNotificationTypes.contains(notificationType):
            guard let device = registry.device(for: session),
                  device.descriptor.capabilities.contains(.notifications),
                  let sink = peerNotificationSink else { return .dropped }
            sink.applyPeerNotification(type: notificationType, fields: fields, from: device)
            return .handled
        case "userDisconnected" where sender == .peer:
            // A peer closing its own link must not tear down the primary's state.
            removeSession(session)
            transport.close(session)
            return .handled
        default:
            return .passToPrimaryHandlers
        }
    }

    /// Call when a session's socket has closed, for any reason.
    @discardableResult
    func sessionClosed(_ session: SessionID) -> ConnectedDevice? {
        removeSession(session)
    }

    /// Call when the server stops and every session is gone.
    func reset() {
        handshakesLock.lock()
        handshakes.removeAll()
        handshakesLock.unlock()
        registry.removeAll()
        notifyObserver()
    }

    // MARK: - Outgoing

    enum MacClipboardDelivery: Equatable {
        /// The same text was just handled; nothing was sent.
        case suppressedAsEcho
        /// Sent over the WebSocket to this many devices (zero when none is connected). The main
        /// phone may be missing from them while another device got the clip.
        case sent(deviceCount: Int, toMainDevice: Bool)
    }

    /// Sends a clip copied on the Mac to every connected device that syncs the clipboard.
    @discardableResult
    func broadcastMacClipboard(_ payload: ClipboardPayload) -> MacClipboardDelivery {
        guard echoGuard.admit(payload, at: now()) else { return .suppressedAsEcho }
        return delivery(send(payload, to: registry.sessions(with: .clipboardText)))
    }

    /// Sends a clip from the Mac to one chosen device only. Returns `false` when that device is
    /// gone or doesn't sync the clipboard.
    @discardableResult
    func sendMacClipboard(_ payload: ClipboardPayload, toDevice session: SessionID) -> Bool {
        guard let device = registry.device(for: session),
              device.descriptor.capabilities.contains(.clipboardText) else { return false }
        echoGuard.note(payload, at: now())
        let delivered = !send(payload, to: [session]).isEmpty
        logger.log("[peers] Clip (\(payload.logDescription)) sent to \(session) only: \(delivered)")
        return delivered
    }

    /// Asks a peer to disconnect. The device stops reconnecting on its own, as when the user
    /// disconnects on the device. Has no effect on the primary, which the existing UI manages.
    func disconnectPeer(_ session: SessionID) {
        guard registry.device(for: session)?.role == .peer else { return }
        if let request = try? JSONSerialization.data(withJSONObject: ["type": "disconnectRequest", "data": [String: Any]()]) {
            transport.send(request, to: session)
        }
        removeSession(session)
    }

    var connectedDevices: [ConnectedDevice] { registry.all }

    /// Makes a connected peer (the Pad, say) the main device: notifications, calls, mirroring and
    /// the rest now come from it. The old main device stays connected as a clipboard peer. The
    /// choice is remembered: this device takes the role back whenever it reconnects.
    /// Returns `false` when the session isn't a connected peer.
    @discardableResult
    func makePrimary(_ session: SessionID) -> Bool {
        guard let device = registry.device(for: session), device.role == .peer else { return false }
        handshakesLock.lock()
        let fields = handshakes[session]
        handshakesLock.unlock()
        guard let fields, registry.promote(session) else { return false }
        logger.log("[peers] \(session) is now the main device")
        mainDevice.preferredDeviceID = device.descriptor.deviceId.isEmpty ? nil : device.descriptor.deviceId
        primary.primaryWillChange()
        primary.adoptPrimary(session, handshake: fields)
        notifyObserver()
        return true
    }

    // MARK: - Handshake

    private func handleHandshake(_ fields: [String: Any], from session: SessionID) {
        guard let device = DeviceDescriptor(handshake: fields) else {
            logger.log("[peers] Ignored a handshake without a device name from \(session)")
            return
        }

        handshakesLock.lock()
        handshakes[session] = fields
        handshakesLock.unlock()

        let currentPrimary = primary.primarySession
        let outcome = HandshakeResolver.resolve(
            session: session,
            device: device,
            isLocalAddress: isLocalAddress(device.targetAddress),
            currentPrimary: currentPrimary,
            primaryDevice: currentPrimary.flatMap { registry.device(for: $0)?.descriptor },
            preferredDeviceID: mainDevice.preferredDeviceID
        )
        logger.log("[peers] Handshake from \(session) (\(device.platform.rawValue)): \(outcome)")

        switch outcome {
        case .ignore:
            return
        case .replacePrimary(let previous):
            registry.remove(previous)
            // Adopt the new primary before closing the old socket, so the old socket's close is
            // never mistaken for the primary device going away.
            adoptAsPrimary(device, session: session, fields: fields)
            transport.close(previous)
        case .primary:
            if let currentPrimary, currentPrimary != session, registry.device(for: currentPrimary) != nil {
                primary.primaryWillChange()
            }
            adoptAsPrimary(device, session: session, fields: fields)
        case .peer:
            let stale = registry.register(makeConnectedDevice(device, session: session, role: .peer))
            sendHandshakeReply(to: session)
            closeStaleSessions(stale)
        }
        notifyObserver()
    }

    private func adoptAsPrimary(_ device: DeviceDescriptor, session: SessionID, fields: [String: Any]) {
        let stale = registry.register(makeConnectedDevice(device, session: session, role: .primary))
        primary.adoptPrimary(session, handshake: fields)
        sendHandshakeReply(to: session)
        closeStaleSessions(stale)
    }

    private func makeConnectedDevice(_ device: DeviceDescriptor, session: SessionID, role: ConnectedDevice.Role) -> ConnectedDevice {
        ConnectedDevice(
            session: session,
            descriptor: device,
            role: role,
            connectedAt: now(),
            route: routeOf(device.targetAddress)
        )
    }

    /// Sessions left behind when a device reconnected before its old socket timed out.
    private func closeStaleSessions(_ sessions: [SessionID]) {
        for stale in sessions {
            logger.log("[peers] Closing stale session \(stale) of a reconnected device")
            transport.close(stale)
        }
    }

    /// Every device, primary or peer, gets its own reply. Upstream replied to the primary only,
    /// so a second device timed out and reconnected in a loop.
    private func sendHandshakeReply(to session: SessionID) {
        guard let reply = replyProvider.handshakeReply() else {
            logger.log("[peers] Could not build the handshake reply")
            return
        }
        transport.send(reply, to: session)
    }

    // MARK: - Clipboard

    private func handleClipboard(_ fields: [String: Any], from session: SessionID) {
        guard let device = registry.device(for: session),
              device.descriptor.capabilities.contains(.clipboardText),
              let payload = ClipboardMessageCodec.decode(fields: fields) else { return }
        guard echoGuard.admit(payload, at: now()) else {
            logger.log("[peers] Dropped a repeated clip from \(session)")
            return
        }

        clipboardSink.applyClipboard(payload, from: device.descriptor)
        let targets = registry.sessions(with: .clipboardText, excluding: session)
        let delivered = send(payload, to: targets)
        logger.log("[peers] Clip from \(session) (\(payload.logDescription)) relayed to \(delivered.count) device(s)")
    }

    /// Relays a clip that came from the main phone over Bluetooth, where it has no session here.
    /// Returns `false` for an echo, which must not go on the Mac's clipboard again either.
    func relayBluetoothClipboard(_ payload: ClipboardPayload) -> Bool {
        guard echoGuard.admit(payload, at: now()) else {
            logger.log("[peers] Dropped a repeated clip from Bluetooth")
            return false
        }
        let delivered = send(payload, to: registry.sessions(with: .clipboardText))
        logger.log("[peers] Clip from Bluetooth (\(payload.logDescription)) relayed to \(delivered.count) device(s)")
        return true
    }

    private func handleClipboardImage(_ fields: [String: Any], from session: SessionID) {
        guard let device = registry.device(for: session),
              device.descriptor.capabilities.contains(.clipboardImage) else { return }
        guard let image = ClipboardImageCodec.decode(fields: fields) else {
            logger.log("[peers] Ignored an invalid or oversized image from \(session)")
            return
        }
        guard echoGuard.admit(fingerprint: image.fingerprint, at: now()) else {
            logger.log("[peers] Dropped a repeated image from \(session)")
            return
        }
        imageSink?.applyClipboardImage(image, from: device.descriptor)
        // A screenshot is shared with the Mac only; a copied image goes to the other devices too.
        guard image.origin == .clipboard else { return }
        let delivered = send(image, to: registry.sessions(with: .clipboardImage, excluding: session))
        logger.log("[peers] Image from \(session) (\(image.logDescription)) relayed to \(delivered.count) device(s)")
    }

    /// Sends an image copied on the Mac to every device that syncs images.
    @discardableResult
    func broadcastMacClipboardImage(_ image: ClipboardImagePayload) -> MacClipboardDelivery {
        guard echoGuard.admit(fingerprint: image.fingerprint, at: now()) else { return .suppressedAsEcho }
        return delivery(send(image, to: registry.sessions(with: .clipboardImage)))
    }

    private func delivery(_ delivered: [SessionID]) -> MacClipboardDelivery {
        let main = primary.primarySession
        return .sent(deviceCount: delivered.count, toMainDevice: delivered.contains { $0 == main })
    }

    private func send(_ image: ClipboardImagePayload, to sessions: [SessionID]) -> [SessionID] {
        guard !sessions.isEmpty, let message = ClipboardImageCodec.encode(image) else { return [] }
        return sessions.filter { transport.send(message, to: $0) }
    }

    /// Returns the sessions that took the clip.
    private func send(_ payload: ClipboardPayload, to sessions: [SessionID]) -> [SessionID] {
        guard !sessions.isEmpty, let message = ClipboardMessageCodec.encode(payload) else { return [] }
        return sessions.filter { transport.send(message, to: $0) }
    }

    // MARK: - Commands

    private func handleCommand(type: String, fields: [String: Any], from session: SessionID) {
        guard let device = registry.device(for: session) else { return }
        guard let command = DeviceCommand(type: type, fields: fields) else {
            logger.log("[peers] Ignored a malformed \(type) from \(session)")
            return
        }
        commandHandler?.handle(command, from: device)
    }

    /// Asks one device to do something. Returns `false` when the device is gone or did not
    /// declare the capability the command needs.
    @discardableResult
    func send(_ command: MacToDeviceCommand, to session: SessionID) -> Bool {
        guard let device = registry.device(for: session),
              device.descriptor.capabilities.contains(command.requiredCapability),
              let message = command.message else { return false }
        return transport.send(message, to: session)
    }

    // MARK: - Battery

    private func recordBattery(_ fields: [String: Any], from session: SessionID) {
        guard let reading = BatteryReading(statusFields: fields),
              registry.updateBattery(reading, for: session) else { return }
        notifyObserver()
    }

    // MARK: - Helpers

    private func senderKind(of session: SessionID) -> PeerMessagePolicy.SenderKind {
        if session == primary.primarySession { return .primary }
        return registry.device(for: session) == nil ? .unidentified : .peer
    }

    @discardableResult
    private func removeSession(_ session: SessionID) -> ConnectedDevice? {
        handshakesLock.lock()
        handshakes.removeValue(forKey: session)
        handshakesLock.unlock()
        let removed = registry.remove(session)
        if removed != nil { notifyObserver() }
        return removed
    }

    private func notifyObserver() {
        observer?.connectedDevicesDidChange(registry.all)
    }
}
