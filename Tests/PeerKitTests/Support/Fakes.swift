import Foundation
@testable import PeerKit

/// Stands in for a socket: an object whose identity becomes a `SessionID`.
final class FakeSocket {
    let label: String
    init(_ label: String) { self.label = label }
    var id: SessionID { SessionID(self) }
}

final class RecordingTransport: PeerTransport {
    private(set) var sent: [(session: SessionID, message: Data)] = []
    private(set) var closed: [SessionID] = []
    var unreachable: Set<SessionID> = []

    func send(_ message: Data, to session: SessionID) -> Bool {
        guard !unreachable.contains(session) else { return false }
        sent.append((session, message))
        return true
    }

    func close(_ session: SessionID) {
        closed.append(session)
    }

    func messages(to session: SessionID) -> [[String: Any]] {
        sent.filter { $0.session == session }.compactMap {
            try? JSONSerialization.jsonObject(with: $0.message) as? [String: Any]
        }
    }

    func types(to session: SessionID) -> [String] {
        messages(to: session).compactMap { $0["type"] as? String }
    }
}

final class FakePrimaryController: PrimarySessionController {
    var primarySession: SessionID?
    private(set) var adopted: [SessionID] = []

    func adoptPrimary(_ session: SessionID, handshake fields: [String: Any]) {
        primarySession = session
        adopted.append(session)
    }

    private(set) var handovers = 0
    func primaryWillChange() { handovers += 1 }
}

final class FakeMainDevicePreference: MainDevicePreference {
    var preferredDeviceID: String?
}

final class FakeReplyProvider: HandshakeReplyProvider {
    var reply: Data? = try? JSONSerialization.data(withJSONObject: ["type": "macInfo", "data": ["name": "Test Mac"]])
    func handshakeReply() -> Data? { reply }
}

final class RecordingClipboardSink: ClipboardSink {
    private(set) var applied: [(payload: ClipboardPayload, deviceName: String)] = []
    func applyClipboard(_ payload: ClipboardPayload, from device: DeviceDescriptor) {
        applied.append((payload, device.name))
    }
}

final class RecordingLogger: PeerLogger {
    private(set) var lines: [String] = []
    func log(_ message: String) { lines.append(message) }
}

final class RecordingObserver: ConnectedDevicesObserver {
    private(set) var snapshots: [[ConnectedDevice]] = []
    func connectedDevicesDidChange(_ devices: [ConnectedDevice]) { snapshots.append(devices) }
}

/// A controllable clock.
final class TestClock {
    var current = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { current = current.addingTimeInterval(seconds) }
}

enum Handshake {
    /// The fields a stock AirSync Android app sends (see JsonUtil.createDeviceInfoJson).
    static func android(id: String, name: String, target: String = "192.168.1.20") -> [String: Any] {
        [
            "id": id,
            "name": name,
            "ipAddress": "192.168.1.50",
            "port": 6996,
            "version": "4.2.1",
            "adbPorts": [String](),
            "isLocked": false,
            "targetIpAddress": target,
        ]
    }

    static func device(_ fields: [String: Any]) -> DeviceDescriptor {
        DeviceDescriptor(handshake: fields)!
    }
}

/// A hub wired to fakes, plus the fakes for assertions.
final class HubFixture {
    let transport = RecordingTransport()
    let primary = FakePrimaryController()
    let mainDevice = FakeMainDevicePreference()
    let replies = FakeReplyProvider()
    let clipboard = RecordingClipboardSink()
    let logger = RecordingLogger()
    let observer = RecordingObserver()
    let clock = TestClock()
    let hub: PeerHub

    init() {
        let clock = self.clock
        hub = PeerHub(
            transport: transport,
            primary: primary,
            mainDevice: mainDevice,
            replyProvider: replies,
            clipboardSink: clipboard,
            logger: logger,
            isLocalAddress: { $0.hasPrefix("192.168.") || $0.hasPrefix("10.") },
            routeOf: { ConnectionRoute.classify(targetAddress: $0, macTunnelAddresses: ["10.20.30.5"]) },
            now: { clock.current }
        )
        hub.observer = observer
    }

    /// Simulates the server's socket-connect callback: the first socket becomes primary.
    func connect(_ socket: FakeSocket) {
        if primary.primarySession == nil { primary.primarySession = socket.id }
    }

    @discardableResult
    func handshake(_ socket: FakeSocket, _ fields: [String: Any]) -> PeerHub.RouteResult {
        hub.route(type: "device", fields: fields, from: socket.id)
    }

    @discardableResult
    func copy(_ text: String, sensitive: Bool = false, on socket: FakeSocket) -> PeerHub.RouteResult {
        var fields: [String: Any] = ["text": text]
        if sensitive { fields["sensitive"] = true }
        return hub.route(type: "clipboardUpdate", fields: fields, from: socket.id)
    }

    /// Simulates the server's socket-closed callback.
    func disconnect(_ socket: FakeSocket) {
        if primary.primarySession == socket.id { primary.primarySession = nil }
        hub.sessionClosed(socket.id)
    }
}
