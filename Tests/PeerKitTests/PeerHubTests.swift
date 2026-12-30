import XCTest
@testable import PeerKit

final class PeerHubTests: XCTestCase {
    private var f: HubFixture!
    private let s24 = FakeSocket("s24"), pad = FakeSocket("pad"), tab = FakeSocket("tab")

    override func setUp() {
        super.setUp()
        f = HubFixture()
    }

    private func connectPhoneAndPad() {
        f.connect(s24)
        f.handshake(s24, Handshake.android(id: "s24", name: "Galaxy S24"))
        f.connect(pad)
        f.handshake(pad, Handshake.android(id: "pad7", name: "Xiaomi Pad 7"))
    }

    // MARK: Handshake

    func testEveryDeviceGetsItsOwnHandshakeReply() {
        connectPhoneAndPad()
        XCTAssertEqual(f.transport.types(to: s24.id), ["macInfo"])
        XCTAssertEqual(f.transport.types(to: pad.id), ["macInfo"], "upstream only answered the primary")
    }

    func testSecondDeviceIsAPeerAndDoesNotTouchThePrimary() {
        connectPhoneAndPad()
        XCTAssertEqual(f.primary.primarySession, s24.id)
        XCTAssertEqual(f.primary.adopted, [s24.id], "the pad must not run the single-device handshake")
        XCTAssertTrue(f.transport.closed.isEmpty, "upstream closed the old primary here")
        XCTAssertEqual(f.hub.connectedDevices.map(\.role), [.primary, .peer])
    }

    func testNonLocalSecondDeviceStillGetsAReply() {
        f.connect(s24)
        f.handshake(s24, Handshake.android(id: "s24", name: "Galaxy S24"))
        f.connect(pad)
        f.handshake(pad, Handshake.android(id: "pad7", name: "Xiaomi Pad 7", target: "100.64.0.9"))
        XCTAssertEqual(f.transport.types(to: pad.id), ["macInfo"])
    }

    func testEachDeviceRecordsHowItReachedTheMac() {
        f.connect(s24)
        f.handshake(s24, Handshake.android(id: "s24", name: "Galaxy S24", target: "127.0.0.1"))
        f.connect(pad)
        f.handshake(pad, Handshake.android(id: "pad7", name: "Xiaomi Pad 7", target: "10.20.30.5"))
        f.connect(tab)
        f.handshake(tab, Handshake.android(id: "tab", name: "Tab", target: "192.168.1.30"))
        let routes = Dictionary(uniqueKeysWithValues: f.hub.connectedDevices.map { ($0.descriptor.name, $0.route) })
        XCTAssertEqual(routes, ["Galaxy S24": .usb, "Xiaomi Pad 7": .vpn, "Tab": .localNetwork])
    }

    func testAPeerCanBecomeTheMainDevice() {
        connectPhoneAndPad()
        XCTAssertTrue(f.hub.makePrimary(pad.id))
        XCTAssertEqual(f.primary.primarySession, pad.id)
        XCTAssertEqual(f.primary.adopted, [s24.id, pad.id], "the Pad runs the single-device handshake now")
        let roles = Dictionary(uniqueKeysWithValues: f.hub.connectedDevices.map { ($0.descriptor.name, $0.role) })
        XCTAssertEqual(roles, ["Galaxy S24": .peer, "Xiaomi Pad 7": .primary])
        XCTAssertTrue(f.transport.closed.isEmpty, "the phone stays connected")
    }

    func testTheChosenMainDeviceTakesTheRoleBackAfterAnOutage() {
        connectPhoneAndPad()
        f.hub.makePrimary(pad.id)
        XCTAssertEqual(f.mainDevice.preferredDeviceID, "pad7")

        // Both drop; the phone is back first and stands in.
        f.hub.sessionClosed(pad.id)
        f.disconnect(pad)
        f.hub.sessionClosed(s24.id)
        let phoneAgain = FakeSocket("s24 again"), padAgain = FakeSocket("pad again")
        f.connect(phoneAgain)
        f.handshake(phoneAgain, Handshake.android(id: "s24", name: "Galaxy S24"))
        XCTAssertEqual(f.primary.primarySession, phoneAgain.id)
        XCTAssertEqual(f.primary.handovers, 1, "only the user's own switch so far")

        f.handshake(padAgain, Handshake.android(id: "pad7", name: "Xiaomi Pad 7"))
        XCTAssertEqual(f.primary.primarySession, padAgain.id)
        XCTAssertEqual(f.primary.handovers, 2)
        let roles = Dictionary(uniqueKeysWithValues: f.hub.connectedDevices.map { ($0.descriptor.name, $0.role) })
        XCTAssertEqual(roles, ["Galaxy S24": .peer, "Xiaomi Pad 7": .primary])
        XCTAssertTrue(f.transport.closed.isEmpty, "both stay connected")
    }

    func testOnlyAConnectedPeerCanBecomeTheMainDevice() {
        connectPhoneAndPad()
        XCTAssertFalse(f.hub.makePrimary(s24.id), "already the main device")
        XCTAssertFalse(f.hub.makePrimary(tab.id), "never connected")
        f.hub.sessionClosed(pad.id)
        XCTAssertFalse(f.hub.makePrimary(pad.id), "gone")
    }

    func testTheOldMainDeviceIsTreatedAsAPeerAfterTheSwitch() {
        connectPhoneAndPad()
        f.hub.makePrimary(pad.id)
        XCTAssertEqual(f.hub.route(type: "call_event", fields: [:], from: s24.id), .dropped)
        XCTAssertEqual(f.hub.route(type: "call_event", fields: [:], from: pad.id), .passToPrimaryHandlers)
    }

    func testAPeersNotificationsGoToTheSinkNamingTheDevice() {
        let sink = RecordingNotificationSink()
        f.hub.peerNotificationSink = sink
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "notification", fields: ["id": "n1"], from: pad.id), .handled)
        XCTAssertEqual(sink.received.map(\.device), ["Xiaomi Pad 7"])
        XCTAssertEqual(f.hub.route(type: "notification", fields: ["id": "n2"], from: s24.id), .passToPrimaryHandlers,
                       "the main device's notifications keep their usual path")
    }

    func testAPeersMacControlsReachTheHandlers() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "remoteControl", fields: ["action": "vol_up"], from: pad.id), .passToPrimaryHandlers)
        XCTAssertEqual(f.hub.route(type: "call_event", fields: [:], from: pad.id), .dropped)
    }

    func testAPeersCallButtonsReachTheHandlers() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "callControlRequest", fields: ["action": "accept"], from: pad.id), .passToPrimaryHandlers)
        XCTAssertEqual(PeerSharingPolicy.callAction(fields: ["action": "Decline"]), "decline")
        XCTAssertNil(PeerSharingPolicy.callAction(fields: ["action": "dial 123"]))
        XCTAssertNil(PeerSharingPolicy.callAction(fields: [:]))
    }

    func testAPeersNotificationsAreDroppedWithoutASink() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "notification", fields: [:], from: pad.id), .dropped)
    }

    func testPrimaryReconnectingLocallyReplacesItsOldSession() {
        f.connect(s24)
        f.handshake(s24, Handshake.android(id: "s24", name: "Galaxy S24"))
        let s24Again = FakeSocket("s24-again")
        f.handshake(s24Again, Handshake.android(id: "s24", name: "Galaxy S24"))
        XCTAssertEqual(f.primary.primarySession, s24Again.id)
        XCTAssertEqual(f.transport.closed, [s24.id])
        XCTAssertEqual(f.hub.connectedDevices.count, 1)
    }

    func testPeerReconnectingClosesItsStaleSession() {
        connectPhoneAndPad()
        let padAgain = FakeSocket("pad-again")
        f.handshake(padAgain, Handshake.android(id: "pad7", name: "Xiaomi Pad 7"))
        XCTAssertEqual(f.transport.closed, [pad.id])
        XCTAssertEqual(f.hub.connectedDevices.map(\.session), [s24.id, padAgain.id])
    }

    func testHandshakeWithoutNameIsIgnored() {
        f.connect(s24)
        _ = f.hub.route(type: "device", fields: ["id": "x"], from: s24.id)
        XCTAssertTrue(f.transport.sent.isEmpty)
        XCTAssertTrue(f.primary.adopted.isEmpty)
    }

    // MARK: Routing

    func testPeerMayNotSendPrimaryOnlyMessages() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "notification", fields: [:], from: pad.id), .dropped)
        XCTAssertEqual(f.hub.route(type: "call_event", fields: [:], from: pad.id), .dropped)
        XCTAssertEqual(f.hub.route(type: "notification", fields: [:], from: s24.id), .passToPrimaryHandlers)
    }

    func testUnidentifiedSessionMayOnlyHandshake() {
        connectPhoneAndPad()
        let stranger = FakeSocket("stranger")
        XCTAssertEqual(f.copy("hi", on: stranger), .dropped)
        XCTAssertTrue(f.clipboard.applied.isEmpty)
    }

    func testPrimaryUserDisconnectGoesToExistingHandler() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "userDisconnected", fields: [:], from: s24.id), .passToPrimaryHandlers)
    }

    func testPeerUserDisconnectRemovesOnlyThePeer() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "userDisconnected", fields: [:], from: pad.id), .handled)
        XCTAssertEqual(f.transport.closed, [pad.id])
        XCTAssertEqual(f.hub.connectedDevices.map(\.session), [s24.id])
        XCTAssertEqual(f.primary.primarySession, s24.id)
    }

    // MARK: Clipboard

    func testClipFromPrimaryReachesTheMacAndEveryPeer() {
        connectPhoneAndPad()
        f.connect(tab)
        f.handshake(tab, Handshake.android(id: "tab", name: "Old tablet"))
        f.copy("from phone", on: s24)

        XCTAssertEqual(f.clipboard.applied.map(\.payload.text), ["from phone"])
        XCTAssertEqual(f.clipboard.applied.first?.deviceName, "Galaxy S24")
        XCTAssertEqual(f.transport.types(to: pad.id).last, "clipboardUpdate")
        XCTAssertEqual(f.transport.types(to: tab.id).last, "clipboardUpdate")
        XCTAssertFalse(f.transport.types(to: s24.id).contains("clipboardUpdate"), "never sent back to the source")
    }

    func testClipFromPeerReachesTheMacAndThePrimary() {
        connectPhoneAndPad()
        f.copy("from pad", on: pad)
        XCTAssertEqual(f.clipboard.applied.map(\.payload.text), ["from pad"])
        XCTAssertEqual(clipTexts(to: s24), ["from pad"])
        XCTAssertTrue(clipTexts(to: pad).isEmpty)
    }

    func testMacClipGoesToEveryDevice() throws {
        connectPhoneAndPad()
        let sent = f.hub.broadcastMacClipboard(try XCTUnwrap(ClipboardPayload(text: "from mac", sensitive: false)))
        XCTAssertEqual(sent, .sent(deviceCount: 2, toMainDevice: true))
        XCTAssertEqual(clipTexts(to: s24), ["from mac"])
        XCTAssertEqual(clipTexts(to: pad), ["from mac"])
    }

    func testMacClipSaysWhetherTheMainPhoneGotIt() throws {
        connectPhoneAndPad()
        // The phone's Wi-Fi drops; the Pad stays, still a peer
        f.hub.sessionClosed(s24.id)
        f.primary.primarySession = nil
        let sent = f.hub.broadcastMacClipboard(try XCTUnwrap(ClipboardPayload(text: "from mac", sensitive: false)))
        XCTAssertEqual(sent, .sent(deviceCount: 1, toMainDevice: false), "so the phone still gets it over Bluetooth")
        XCTAssertEqual(clipTexts(to: pad), ["from mac"])
    }

    func testClipOverBluetoothReachesTheOtherDevicesOnce() throws {
        connectPhoneAndPad()
        f.hub.sessionClosed(s24.id)
        f.primary.primarySession = nil
        let clip = try XCTUnwrap(ClipboardPayload(text: "482913", sensitive: true))
        XCTAssertTrue(f.hub.relayBluetoothClipboard(clip))
        XCTAssertFalse(f.hub.relayBluetoothClipboard(clip), "an echo")
        XCTAssertEqual(clipTexts(to: pad), ["482913"])
        let relayed = f.transport.messages(to: pad.id).last
        XCTAssertEqual((relayed?["data"] as? [String: Any])?["sensitive"] as? Bool, true)
        for line in f.logger.lines { XCTAssertFalse(line.contains("482913"), line) }
    }

    func testSensitiveFlagSurvivesTheRelay() {
        connectPhoneAndPad()
        f.copy("482913", sensitive: true, on: s24)
        let relayed = f.transport.messages(to: pad.id).last
        XCTAssertEqual((relayed?["data"] as? [String: Any])?["sensitive"] as? Bool, true)
        XCTAssertEqual(f.clipboard.applied.last?.payload.sensitive, true)
    }

    func testClipboardTextNeverReachesTheLog() {
        connectPhoneAndPad()
        f.copy("correct horse battery staple", sensitive: true, on: s24)
        f.copy("ordinary text", on: pad)
        _ = f.hub.broadcastMacClipboard(ClipboardPayload(text: "mac secret", sensitive: true)!)
        for line in f.logger.lines {
            XCTAssertFalse(line.contains("correct horse"), line)
            XCTAssertFalse(line.contains("ordinary text"), line)
            XCTAssertFalse(line.contains("mac secret"), line)
        }
    }

    func testRepeatedClipIsNotRelayedTwice() {
        connectPhoneAndPad()
        f.copy("same", on: s24)
        f.clock.advance(0.5)
        f.copy("same", on: s24)   // e.g. once over the WebSocket and once more by a retry
        f.clock.advance(0.5)
        f.copy("same", on: pad)   // a device echoing what it just received
        XCTAssertEqual(f.clipboard.applied.count, 1)
        XCTAssertEqual(clipTexts(to: pad), ["same"])
        XCTAssertTrue(clipTexts(to: s24).isEmpty)
    }

    func testRepeatedMacClipIsReportedAsAnEcho() {
        connectPhoneAndPad()
        let payload = ClipboardPayload(text: "twice", sensitive: false)!
        XCTAssertEqual(f.hub.broadcastMacClipboard(payload), .sent(deviceCount: 2, toMainDevice: true))
        XCTAssertEqual(f.hub.broadcastMacClipboard(payload), .suppressedAsEcho)
    }

    func testMacClipWithNoDeviceConnectedReportsZero() {
        XCTAssertEqual(f.hub.broadcastMacClipboard(ClipboardPayload(text: "alone", sensitive: false)!), .sent(deviceCount: 0, toMainDevice: false))
    }

    func testMacClipEchoedBackByAPhoneIsDropped() {
        connectPhoneAndPad()
        _ = f.hub.broadcastMacClipboard(ClipboardPayload(text: "mac", sensitive: false)!)
        f.clock.advance(1)
        f.copy("mac", on: s24)
        XCTAssertTrue(f.clipboard.applied.isEmpty)
    }

    func testUnreachableDeviceDoesNotStopTheOthers() {
        connectPhoneAndPad()
        f.connect(tab)
        f.handshake(tab, Handshake.android(id: "tab", name: "Old tablet"))
        f.transport.unreachable = [pad.id]
        let sent = f.hub.broadcastMacClipboard(ClipboardPayload(text: "x", sensitive: false)!)
        XCTAssertEqual(sent, .sent(deviceCount: 2, toMainDevice: true))
        XCTAssertEqual(clipTexts(to: tab), ["x"])
    }

    func testDeviceWithoutClipboardCapabilityIsSkipped() {
        f.connect(s24)
        f.handshake(s24, Handshake.android(id: "s24", name: "Galaxy S24"))
        var fields = Handshake.android(id: "watch", name: "Watch")
        fields["capabilities"] = ["notifications"]
        f.handshake(pad, fields)
        f.copy("x", on: s24)
        XCTAssertTrue(clipTexts(to: pad).isEmpty)
        XCTAssertEqual(f.copy("y", on: pad), .handled)
        XCTAssertEqual(f.clipboard.applied.count, 1, "its clips are ignored too")
    }

    // MARK: Send to one device

    func testSendToOneDeviceReachesOnlyThatDevice() {
        connectPhoneAndPad()
        XCTAssertTrue(f.hub.sendMacClipboard(ClipboardPayload(text: "for the pad", sensitive: false)!, toDevice: pad.id))
        XCTAssertEqual(clipTexts(to: pad), ["for the pad"])
        XCTAssertTrue(clipTexts(to: s24).isEmpty)
    }

    func testSendToOneDeviceWorksEvenRightAfterTheSameBroadcast() {
        connectPhoneAndPad()
        let payload = ClipboardPayload(text: "again", sensitive: false)!
        _ = f.hub.broadcastMacClipboard(payload)
        XCTAssertTrue(f.hub.sendMacClipboard(payload, toDevice: pad.id), "an explicit send is never treated as an echo")
    }

    func testEchoOfATargetedSendIsDropped() {
        connectPhoneAndPad()
        _ = f.hub.sendMacClipboard(ClipboardPayload(text: "to pad", sensitive: false)!, toDevice: pad.id)
        f.clock.advance(0.5)
        f.copy("to pad", on: pad)
        XCTAssertTrue(f.clipboard.applied.isEmpty)
        XCTAssertTrue(clipTexts(to: s24).isEmpty, "the phone doesn't get the pad's clip by way of an echo")
    }

    func testSendToUnknownOrNonClipboardDeviceFails() {
        connectPhoneAndPad()
        XCTAssertFalse(f.hub.sendMacClipboard(ClipboardPayload(text: "x", sensitive: false)!, toDevice: FakeSocket("gone").id))
    }

    // MARK: Battery

    private func status(level: Int, charging: Bool) -> [String: Any] {
        ["battery": ["level": level, "isCharging": charging], "isPaired": true,
         "music": ["isPlaying": false, "title": "", "artist": "", "volume": 5, "isMuted": false]]
    }

    func testPeerBatteryIsRecordedButItsStatusGoesNoFurther() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "status", fields: status(level: 18, charging: false), from: pad.id), .handled)
        XCTAssertEqual(f.hub.connectedDevices.last?.battery, BatteryReading(level: 18, isCharging: false))
    }

    func testPrimaryStatusIsRecordedAndStillHandledAsBefore() {
        connectPhoneAndPad()
        XCTAssertEqual(f.hub.route(type: "status", fields: status(level: 77, charging: true), from: s24.id), .passToPrimaryHandlers)
        XCTAssertEqual(f.hub.connectedDevices.first?.battery, BatteryReading(level: 77, isCharging: true))
    }

    func testUnchangedBatteryDoesNotNotify() {
        connectPhoneAndPad()
        let before = f.observer.snapshots.count
        _ = f.hub.route(type: "status", fields: status(level: 50, charging: false), from: pad.id)
        _ = f.hub.route(type: "status", fields: status(level: 50, charging: false), from: pad.id)
        XCTAssertEqual(f.observer.snapshots.count, before + 1)
    }

    func testMalformedBatteryIsIgnoredAndLevelsAreClamped() {
        connectPhoneAndPad()
        _ = f.hub.route(type: "status", fields: ["battery": ["level": "high"]], from: pad.id)
        XCTAssertNil(f.hub.connectedDevices.last?.battery)
        _ = f.hub.route(type: "status", fields: status(level: 140, charging: false), from: pad.id)
        XCTAssertEqual(f.hub.connectedDevices.last?.battery?.level, 100)
    }

    // MARK: Disconnects

    func testPeerDropLeavesThePrimaryAlone() {
        connectPhoneAndPad()
        f.disconnect(pad)
        XCTAssertEqual(f.primary.primarySession, s24.id)
        XCTAssertEqual(f.hub.connectedDevices.map(\.session), [s24.id])
        f.copy("still works", on: s24)
        XCTAssertEqual(f.clipboard.applied.count, 1)
    }

    func testDisconnectPeerSendsARequestAndForgetsIt() {
        connectPhoneAndPad()
        f.hub.disconnectPeer(pad.id)
        XCTAssertEqual(f.transport.types(to: pad.id).last, "disconnectRequest")
        XCTAssertEqual(f.hub.connectedDevices.count, 1)
        f.hub.disconnectPeer(s24.id)
        XCTAssertFalse(f.transport.types(to: s24.id).contains("disconnectRequest"), "the primary is not managed here")
    }

    func testObserverSeesEveryChange() {
        connectPhoneAndPad()
        f.disconnect(pad)
        XCTAssertEqual(f.observer.snapshots.map(\.count), [1, 2, 1])
    }

    private func clipTexts(to socket: FakeSocket) -> [String] {
        f.transport.messages(to: socket.id)
            .filter { $0["type"] as? String == "clipboardUpdate" }
            .compactMap { ($0["data"] as? [String: Any])?["text"] as? String }
    }
}

private final class RecordingNotificationSink: PeerNotificationSink {
    private(set) var received: [(type: String, device: String)] = []
    func applyPeerNotification(type: String, fields: [String: Any], from device: ConnectedDevice) {
        received.append((type, device.descriptor.name))
    }
}
