import Foundation
import PhoneSimulator
@testable import PeerKit

/// Behaves like the stock AirSync Android app as far as the Mac can tell: same handshake, the
/// fork's secure channel, same clipboard messages, the same "connected only after macInfo" rule, and the
/// same 5-second window in which it does not send back text it has just received
/// (ClipboardSyncManager). `echoesEverything` turns that window off to model a misbehaving client.
final class FakeAndroidDevice {
    let id: String
    let name: String
    let socket = FakeSocket("device")
    private let pairingKey: Data
    private var link: SimulatedPhoneLink
    private let network: LoopbackNetwork
    private let targetAddress: String
    var echoesEverything = false

    private(set) var session: SessionID?
    private(set) var isConnected = false
    private(set) var stoppedReconnecting = false
    private(set) var clipboard: String?
    private(set) var received: [(type: String, data: [String: Any])] = []
    private var lastReceivedClip: (text: String, at: Date)?
    private(set) var undecryptable = 0
    /// Every frame this device sent, as someone listening on the network would record them.
    private(set) var sentFrames: [String] = []

    static let echoWindow: TimeInterval = 5

    init(id: String, name: String, network: LoopbackNetwork, pairingKey: Data, targetAddress: String = "192.168.1.20") {
        self.id = id
        self.name = name
        self.network = network
        self.pairingKey = pairingKey
        self.link = SimulatedPhoneLink(key: pairingKey)
        self.targetAddress = targetAddress
    }

    func connect() {
        link = SimulatedPhoneLink(key: pairingKey)
        network.open(self) { self.session = $0 }
        // The handshake is done by now, or this device was refused and can't seal anything.
        send(type: "device", data: Handshake.android(id: id, name: name, target: targetAddress))
    }

    func disconnectByUser() {
        guard let session else { return }
        send(type: "userDisconnected", data: [:])
        isConnected = false
        network.socketClosed(session)
    }

    func dropConnection() {
        guard let session else { return }
        isConnected = false
        network.socketClosed(session)
    }

    /// The user copied text on this device (auto-capture through Shizuku or accessibility).
    func copy(_ text: String, sensitive: Bool = false) {
        clipboard = text
        if !echoesEverything, let last = lastReceivedClip, last.text == text,
           network.clock.current.timeIntervalSince(last.at) < Self.echoWindow {
            return
        }
        var data: [String: Any] = ["text": text]
        if sensitive { data["sensitive"] = true }
        send(type: "clipboardUpdate", data: data)
    }

    func receive(_ wire: String) {
        guard link.isSecured else {
            if let answer = link.proof(forHello: wire) ?? link.ok(forConfirm: wire) { transmit(answer) }
            return
        }
        guard let data = link.open(wire),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else {
            undecryptable += 1
            return
        }
        let fields = object["data"] as? [String: Any] ?? [:]
        received.append((type, fields))
        switch type {
        case "macInfo":
            isConnected = true
        case "clipboardUpdate":
            guard let text = fields["text"] as? String else { return }
            lastReceivedClip = (text, network.clock.current)
            // Writing the clipboard fires the device's own clipboard listener.
            copy(text, sensitive: (fields["sensitive"] as? Bool) ?? false)
        case "disconnectRequest":
            stoppedReconnecting = true
            dropConnection()
        default:
            break
        }
    }

    func socketClosedByMac() {
        isConnected = false
    }

    var receivedClips: [String] {
        received.filter { $0.type == "clipboardUpdate" }.compactMap { $0.data["text"] as? String }
    }

    func send(type: String, data: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: ["type": type, "data": data]),
              let wire = link.seal(json) else { return }
        transmit(wire)
    }

    private func transmit(_ wire: String) {
        guard let session else { return }
        sentFrames.append(wire)
        network.receive(wire, from: session)
    }
}
