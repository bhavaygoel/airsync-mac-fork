import XCTest
@testable import FeatureLogic
@testable import PeerKit

/// End-to-end runs with simulated Android devices: real JSON, the real secure channel, the same
/// handshake and clipboard behaviour as the stock app. Covers the plan's acceptance tests that
/// do not need real hardware.
final class MultiDeviceIntegrationTests: XCTestCase {
    private let pairingKey = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
    private var network: LoopbackNetwork!
    private var s24: FakeAndroidDevice!
    private var pad: FakeAndroidDevice!

    override func setUp() {
        super.setUp()
        network = LoopbackNetwork(pairingKey: pairingKey)
        s24 = FakeAndroidDevice(id: "s24", name: "Galaxy S24", network: network, pairingKey: pairingKey)
        pad = FakeAndroidDevice(id: "pad7", name: "Xiaomi Pad 7", network: network, pairingKey: pairingKey)
    }

    func testBothDevicesCompleteTheirHandshakeInEitherOrder() {
        s24.connect()
        pad.connect()
        XCTAssertTrue(s24.isConnected)
        XCTAssertTrue(pad.isConnected, "the second device must get macInfo, or Android times out and loops")

        let other = LoopbackNetwork(pairingKey: pairingKey)
        let padFirst = FakeAndroidDevice(id: "pad7", name: "Pad", network: other, pairingKey: pairingKey)
        let phoneSecond = FakeAndroidDevice(id: "s24", name: "S24", network: other, pairingKey: pairingKey)
        padFirst.connect()
        phoneSecond.connect()
        XCTAssertTrue(padFirst.isConnected)
        XCTAssertTrue(phoneSecond.isConnected)
        XCTAssertEqual(other.primarySession, padFirst.session, "first to connect stays primary")
    }

    func testCopyOnPhoneReachesMacAndPad() {
        connectBoth()
        s24.copy("hello from the phone")
        XCTAssertEqual(network.macClipboard.map(\.text), ["hello from the phone"])
        XCTAssertEqual(pad.clipboard, "hello from the phone")
        XCTAssertEqual(s24.receivedClips, [], "not echoed back to the phone")
    }

    func testCopyOnPadReachesMacAndPhone() {
        connectBoth()
        pad.copy("hello from the pad")
        XCTAssertEqual(network.macClipboard.map(\.text), ["hello from the pad"])
        XCTAssertEqual(s24.clipboard, "hello from the pad")
    }

    func testCopyOnMacReachesBothDevices() {
        connectBoth()
        network.copyOnMac("hello from the mac")
        XCTAssertEqual(s24.clipboard, "hello from the mac")
        XCTAssertEqual(pad.clipboard, "hello from the mac")
        XCTAssertTrue(network.macClipboard.isEmpty, "nothing came back to the Mac")
    }

    func testRapidCopiesProduceNoLoopsOrDuplicates() {
        connectBoth()
        for i in 0..<20 {
            (i.isMultiple(of: 2) ? s24 : pad)!.copy("clip \(i)")
            network.clock.advance(0.1)
            if i.isMultiple(of: 3) { network.copyOnMac("mac \(i)") }
            network.clock.advance(0.1)
        }
        XCTAssertEqual(network.macClipboard.count, 20)
        XCTAssertEqual(Set(network.macClipboard.map(\.text)).count, 20)
        XCTAssertEqual(s24.receivedClips.count, Set(s24.receivedClips).count, "no duplicates on the phone")
        XCTAssertEqual(pad.receivedClips.count, Set(pad.receivedClips).count, "no duplicates on the pad")
    }

    func testMisbehavingDevicesThatEchoEverythingCannotStartALoop() {
        connectBoth()
        s24.echoesEverything = true
        pad.echoesEverything = true
        let before = network.deliveredCount
        s24.copy("ping-pong")
        XCTAssertEqual(network.macClipboard.count, 1)
        XCTAssertLessThanOrEqual(network.deliveredCount - before, 2, "the Mac's echo guard stops the bounce")
    }

    func testSensitiveClipKeepsItsFlagAndStaysOutOfLogs() {
        connectBoth()
        s24.copy("739104", sensitive: true)
        XCTAssertEqual(network.macClipboard.last?.sensitive, true)
        let relayed = pad.received.last { $0.type == "clipboardUpdate" }
        XCTAssertEqual(relayed?.data["sensitive"] as? Bool, true)
        XCTAssertFalse(network.logLines.contains { $0.contains("739104") })
    }

    func testPeerDropDoesNotAffectThePrimary() {
        connectBoth()
        pad.dropConnection()
        XCTAssertEqual(network.primarySession, s24.session)
        s24.copy("after the pad left")
        XCTAssertEqual(network.macClipboard.last?.text, "after the pad left")
    }

    func testPeerUserDisconnectDoesNotAffectThePrimary() {
        connectBoth()
        pad.disconnectByUser()
        XCTAssertEqual(network.primarySession, s24.session)
        XCTAssertEqual(network.hub.connectedDevices.map(\.descriptor.name), ["Galaxy S24"])
        XCTAssertFalse(network.primaryOnlyMessages.contains("userDisconnected"))
    }

    func testPeerCannotSendPrimaryOnlyMessages() {
        connectBoth()
        let before = network.primaryOnlyMessages.count
        // A peer's notification goes to the peer notification sink, never to the main device's handlers.
        sendRaw(from: pad, ["type": "notification", "data": ["id": "1", "title": "t", "body": "b", "app": "a", "package": "p"]])
        XCTAssertEqual(network.primaryOnlyMessages.count, before)
        sendRaw(from: s24, ["type": "notification", "data": ["id": "1"]])
        XCTAssertEqual(network.primaryOnlyMessages.last, "notification")
    }

    func testDeviceThatReconnectsReplacesItsOldSession() {
        connectBoth()
        let padAgain = FakeAndroidDevice(id: "pad7", name: "Xiaomi Pad 7", network: network, pairingKey: pairingKey)
        padAgain.connect()
        XCTAssertTrue(padAgain.isConnected)
        XCTAssertFalse(pad.isConnected, "the stale session was closed")
        XCTAssertEqual(network.hub.connectedDevices.count, 2)
        s24.copy("x")
        XCTAssertEqual(padAgain.clipboard, "x")
    }

    func testDisconnectFromTheMacStopsThePeerReconnecting() {
        connectBoth()
        network.hub.disconnectPeer(pad.session!)
        XCTAssertTrue(pad.stoppedReconnecting)
        XCTAssertFalse(pad.isConnected)
        XCTAssertEqual(network.hub.connectedDevices.count, 1)
    }

    func testDeviceWithTheWrongKeyGetsNothingUseful() {
        connectBoth()
        let intruder = FakeAndroidDevice(id: "evil", name: "Evil", network: network, pairingKey: Data(repeating: 1, count: 32))
        intruder.connect()
        XCTAssertFalse(intruder.isConnected)
        XCTAssertEqual(network.refusals, [.wrongKey])
        s24.copy("private")
        XCTAssertNil(intruder.clipboard)
        XCTAssertEqual(network.hub.connectedDevices.count, 2)
    }

    func testAnUnprovenDeviceNeverBecomesTheMainDevice() {
        let intruder = FakeAndroidDevice(id: "evil", name: "Evil", network: network, pairingKey: Data(repeating: 1, count: 32))
        intruder.connect()
        XCTAssertNil(network.primarySession, "it was first, but it is no session")
        connectBoth()
        XCTAssertEqual(network.primarySession, s24.session)
    }

    func testRecordedTrafficPlayedBackDoesNothing() {
        connectBoth()
        s24.send(type: "remoteControl", data: ["action": "lock_screen"])
        XCTAssertEqual(network.primaryOnlyMessages.filter { $0 == "remoteControl" }.count, 1)
        let recorded = s24.sentFrames
        let main = network.primarySession

        // Someone on the network opens a connection of their own and repeats every frame.
        let replayer = FakeAndroidDevice(id: "replay", name: "Replay", network: network, pairingKey: Data(count: 32))
        for frame in recorded {
            network.open(replayer) { _ in }
            network.receive(frame, from: SessionID(replayer.socket))
        }
        XCTAssertEqual(network.primaryOnlyMessages.filter { $0 == "remoteControl" }.count, 1, "the command ran once")
        XCTAssertEqual(network.primarySession, main, "the real phone wasn't pushed off")
        XCTAssertTrue(s24.isConnected)
        XCTAssertEqual(network.hub.connectedDevices.count, 2)
    }

    func testReconnectingGetsAFreshSecureSession() {
        connectBoth()
        s24.dropConnection()
        s24.connect()
        XCTAssertTrue(s24.isConnected)
        s24.copy("after reconnecting")
        XCTAssertEqual(network.macClipboard.last?.text, "after reconnecting")
        XCTAssertEqual(network.refusals, [])
    }

    private func connectBoth() {
        s24.connect()
        pad.connect()
        XCTAssertTrue(s24.isConnected && pad.isConnected)
    }

    private func sendRaw(from device: FakeAndroidDevice, _ object: [String: Any]) {
        device.send(type: object["type"] as! String, data: object["data"] as! [String: Any])
    }
}
