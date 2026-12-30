import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import FeatureLogic
@testable import PeerKit

/// An in-memory stand-in for the Mac's WebSocket server. It does what WebSocketServer's socket
/// callbacks do (secure handshake, first secured session becomes primary, open, decode, route
/// through PeerHub, seal replies) without a real socket, so the device logic can be tested end to end.
final class LoopbackNetwork: PeerTransport, PrimarySessionController, HandshakeReplyProvider, ClipboardSink, PeerLogger {
    let clock: TestClock
    private let pairingKey: SymmetricKey
    private var links: [SessionID: WiFiSecureLink] = [:]
    private var devices: [SessionID: FakeAndroidDevice] = [:]
    private(set) var hub: PeerHub!

    // Mac-side state the assertions look at.
    var primarySession: SessionID?
    private(set) var macClipboard: [ClipboardPayload] = []
    private(set) var logLines: [String] = []
    private(set) var primaryOnlyMessages: [String] = []
    private(set) var deliveredCount = 0
    private(set) var refusals: [WiFiSecureLink.Refusal] = []

    init(pairingKey: Data, clock: TestClock = TestClock()) {
        self.pairingKey = SymmetricKey(data: pairingKey)
        self.clock = clock
        hub = PeerHub(
            transport: self,
            primary: self,
            mainDevice: FakeMainDevicePreference(),
            replyProvider: self,
            clipboardSink: self,
            logger: self,
            isLocalAddress: { $0.hasPrefix("192.168.") },
            now: { [clock] in clock.current }
        )
    }

    // MARK: Socket events, as WebSocketServer's callbacks see them

    /// Hands out the session before the Mac's first frame, as a real socket is open by then.
    func open(_ device: FakeAndroidDevice, opened: (SessionID) -> Void) {
        let session = SessionID(device.socket)
        devices[session] = device
        opened(session)
        var link = WiFiSecureLink()
        let hello = link.begin(sharedKey: pairingKey)
        links[session] = link
        device.receive(hello)
    }

    func receive(_ wire: String, from session: SessionID) {
        guard let event = links[session]?.receive(wire) else { return }
        switch event {
        case .reply(let frame):
            devices[session]?.receive(frame)
        case .secured:
            if primarySession == nil { primarySession = session }
        case .refused(let refusal):
            refusals.append(refusal)
            close(session)
        case .message(let data):
            route(data, from: session)
        }
    }

    private func route(_ data: Data, from session: SessionID) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return }
        let fields = object["data"] as? [String: Any] ?? [:]
        if hub.route(type: type, fields: fields, from: session) == .passToPrimaryHandlers {
            primaryOnlyMessages.append(type)
        }
    }

    func socketClosed(_ session: SessionID) {
        guard devices.removeValue(forKey: session) != nil else { return }
        links.removeValue(forKey: session)
        if primarySession == session { primarySession = nil }
        hub.sessionClosed(session)
    }

    // MARK: PeerTransport

    func send(_ message: Data, to session: SessionID) -> Bool {
        guard let device = devices[session], let wire = links[session]?.seal(message) else { return false }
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

    func primaryWillChange() {}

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
