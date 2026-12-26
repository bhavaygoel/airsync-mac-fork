import XCTest
@testable import PeerKit

/// End-to-end runs with simulated Android devices: real JSON, real AES-GCM on macOS, the same
/// handshake and clipboard behaviour as the stock app. Covers the plan's acceptance tests that
/// do not need real hardware.
final class MultiDeviceIntegrationTests: XCTestCase {
    private var cipher: WireCipher!
    private var network: LoopbackNetwork!
    private var s24: FakeAndroidDevice!
    private var pad: FakeAndroidDevice!

    override func setUp() {
        super.setUp()
        cipher = TestCiphers.shared()
        network = LoopbackNetwork(macCipher: cipher)
        s24 = FakeAndroidDevice(id: "s24", name: "Galaxy S24", network: network, cipher: cipher)
        pad = FakeAndroidDevice(id: "pad7", name: "Xiaomi Pad 7", network: network, cipher: cipher)
    }

    func testBothDevicesCompleteTheirHandshakeInEitherOrder() {
        s24.connect()
        pad.connect()
        XCTAssertTrue(s24.isConnected)
        XCTAssertTrue(pad.isConnected, "the second device must get macInfo, or Android times out and loops")

        let other = LoopbackNetwork(macCipher: cipher)
        let padFirst = FakeAndroidDevice(id: "pad7", name: "Pad", network: other, cipher: cipher)
        let phoneSecond = FakeAndroidDevice(id: "s24", name: "S24", network: other, cipher: cipher)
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
        let padAgain = FakeAndroidDevice(id: "pad7", name: "Xiaomi Pad 7", network: network, cipher: cipher)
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

    #if canImport(CryptoKit)
    func testDeviceWithTheWrongKeyGetsNothingUseful() {
        connectBoth()
        let intruder = FakeAndroidDevice(id: "evil", name: "Evil", network: network,
                                         cipher: AESGCMCipher(base64Key: AESGCMCipher.randomKeyBase64()))
        intruder.connect()
        XCTAssertFalse(intruder.isConnected, "its handshake could not be decrypted, so no reply")
        s24.copy("private")
        XCTAssertNil(intruder.clipboard)
        XCTAssertEqual(network.hub.connectedDevices.count, 2)
    }
    #endif

    private func connectBoth() {
        s24.connect()
        pad.connect()
        XCTAssertTrue(s24.isConnected && pad.isConnected)
    }

    private func sendRaw(from device: FakeAndroidDevice, _ object: [String: Any]) {
        let json = try! JSONSerialization.data(withJSONObject: object)
        network.receive(cipher.seal(json)!, from: device.session!)
    }
}
