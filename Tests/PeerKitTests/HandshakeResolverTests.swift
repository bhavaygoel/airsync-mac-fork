import XCTest
@testable import PeerKit

final class HandshakeResolverTests: XCTestCase {
    private let phone = Handshake.device(Handshake.android(id: "s24", name: "Galaxy S24"))
    private let pad = Handshake.device(Handshake.android(id: "pad7", name: "Xiaomi Pad 7"))
    private let a = FakeSocket("a"), b = FakeSocket("b")

    func testFirstDeviceBecomesPrimary() {
        XCTAssertEqual(resolve(pad, session: a, local: true, primary: nil, primaryDevice: nil), .primary)
    }

    func testSameSessionStaysPrimary() {
        XCTAssertEqual(resolve(pad, session: a, local: true, primary: a.id, primaryDevice: pad), .primary)
    }

    func testDifferentDeviceJoinsAsPeerEvenFromANonLocalAddress() {
        XCTAssertEqual(resolve(pad, session: b, local: true, primary: a.id, primaryDevice: phone), .peer)
        XCTAssertEqual(resolve(pad, session: b, local: false, primary: a.id, primaryDevice: phone), .peer)
    }

    func testSameDeviceReconnectingLocallyReplacesPrimary() {
        XCTAssertEqual(resolve(phone, session: b, local: true, primary: a.id, primaryDevice: phone),
                       .replacePrimary(previous: a.id))
    }

    func testSameDeviceReconnectingOverAVPNReplacesPrimary() {
        // Left home: the Wi-Fi socket may still look open on the Mac when the tunnel one arrives
        XCTAssertEqual(resolve(phone, session: b, local: false, primary: a.id, primaryDevice: phone),
                       .replacePrimary(previous: a.id))
    }

    func testClientWithoutIdOnANonLocalAddressIsIgnored() {
        let oldClient = Handshake.device(Handshake.android(id: "", name: "Old phone"))
        XCTAssertEqual(resolve(oldClient, session: b, local: false, primary: a.id, primaryDevice: oldClient), .ignore)
        XCTAssertEqual(resolve(oldClient, session: b, local: false, primary: a.id, primaryDevice: phone), .ignore)
    }

    func testPrimarySocketThatHasNotIdentifiedItselfIsNotKickedOut() {
        XCTAssertEqual(resolve(pad, session: b, local: true, primary: a.id, primaryDevice: nil), .primary)
    }

    func testThePreferredDeviceTakesTheRoleBack() {
        XCTAssertEqual(resolve(phone, session: b, local: true, primary: a.id, primaryDevice: pad, preferred: "s24"), .primary)
        XCTAssertEqual(resolve(pad, session: b, local: true, primary: a.id, primaryDevice: phone, preferred: "s24"), .peer)
    }

    func testClientsWithoutIdsKeepUpstreamSingleDeviceBehaviour() {
        let oldClient = Handshake.device(Handshake.android(id: "", name: "Old phone"))
        XCTAssertFalse(HandshakeResolver.isDifferentDevice(oldClient, phone))
        XCTAssertEqual(resolve(oldClient, session: b, local: true, primary: a.id, primaryDevice: phone),
                       .replacePrimary(previous: a.id))
    }

    private func resolve(_ device: DeviceDescriptor, session: FakeSocket, local: Bool,
                         primary: SessionID?, primaryDevice: DeviceDescriptor?,
                         preferred: String? = nil) -> HandshakeOutcome {
        HandshakeResolver.resolve(session: session.id, device: device, isLocalAddress: local,
                                  currentPrimary: primary, primaryDevice: primaryDevice, preferredDeviceID: preferred)
    }
}
