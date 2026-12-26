import Foundation
@testable import PeerKit

/// An in-memory stand-in for the Mac's WebSocket server. It does what WebSocketServer's socket
/// callbacks do (first socket becomes primary, decrypt, decode, route through PeerHub, encrypt
/// replies) without a real socket, so the device logic can be tested end to end.
final class LoopbackNetwork: PeerTransport, PrimarySessionController, HandshakeReplyProvider, ClipboardSink, PeerLogger {
    let clock: TestClock
    private let macCipher: WireCipher
    private var devices: [SessionID: FakeAndroidDevice] = [:]
    private(set) var hub: PeerHub!

    // Mac-side state the assertions look at.
    var primarySession: SessionID?
    private(set) var macClipboard: [ClipboardPayload] = []
    private(set) var logLines: [String] = []
    private(set) var primaryOnlyMessages: [String] = []
    private(set) var deliveredCount = 0

    init(macCipher: WireCipher, clock: TestClock = TestClock()) {
        self.macCipher = macCipher
        self.clock = clock
        hub = PeerHub(
            transport: self,
            primary: self,
            replyProvider: self,
            clipboardSink: self,
            logger: self,
            isLocalAddress: { $0.hasPrefix("192.168.") },
            now: { [clock] in clock.current }
        )
    }

    // MARK: Socket events, as WebSocketServer's callbacks see them

    func open(_ device: FakeAndroidDevice) -> SessionID {
        let session = SessionID(device.socket)
        devices[session] = device
        if primarySession == nil { primarySession = session }
        return session
    }

    func receive(_ wire: String, from session: SessionID) {
        guard devices[session] != nil,
              let data = macCipher.open(wire),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return }
        let fields = object["data"] as? [String: Any] ?? [:]
        if hub.route(type: type, fields: fields, from: session) == .passToPrimaryHandlers {
            primaryOnlyMessages.append(type)
        }
    }

    func socketClosed(_ session: SessionID) {
        guard devices.removeValue(forKey: session) != nil else { return }
        if primarySession == session { primarySession = nil }
        hub.sessionClosed(session)
    }

    // MARK: PeerTransport

    func send(_ message: Data, to session: SessionID) -> Bool {
        guard let device = devices[session], let wire = macCipher.seal(message) else { return false }
        deliveredCount += 1
        device.receive(wire)
        return true
    }

    func close(_ session: SessionID) {
        devices[session]?.socketClosedByMac()
        socketClosed(session)
    }

    // MARK: Mac-side collaborators

    func adoptPrimary(_ session: SessionID, handshake fields: [String: Any]) {
        primarySession = session
    }

    func handshakeReply() -> Data? {
        try? JSONSerialization.data(withJSONObject: ["type": "macInfo", "data": ["name": "MacBook", "version": "fork"]])
    }

    func applyClipboard(_ payload: ClipboardPayload, from device: DeviceDescriptor) {
        macClipboard.append(payload)
    }

    func log(_ message: String) {
        logLines.append(message)
    }

    /// The Mac's clipboard monitor noticed a copy.
    func copyOnMac(_ text: String, sensitive: Bool = false) {
        hub.broadcastMacClipboard(ClipboardPayload(text: text, sensitive: sensitive)!)
    }
}
