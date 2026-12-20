import XCTest
@testable import PeerKit

final class DeviceRegistryTests: XCTestCase {
    private let registry = DeviceRegistry()
    private let a = FakeSocket("a"), b = FakeSocket("b"), c = FakeSocket("c")
    private let start = Date(timeIntervalSince1970: 0)

    private func device(_ socket: FakeSocket, id: String, role: ConnectedDevice.Role, at offset: TimeInterval = 0) -> ConnectedDevice {
        ConnectedDevice(session: socket.id,
                        descriptor: Handshake.device(Handshake.android(id: id, name: id)),
                        role: role,
                        connectedAt: start.addingTimeInterval(offset))
    }

    func testListsPrimaryFirstThenByConnectionTime() {
        registry.register(device(b, id: "pad", role: .peer, at: 1))
        registry.register(device(c, id: "tab", role: .peer, at: 2))
        registry.register(device(a, id: "s24", role: .primary, at: 3))
        XCTAssertEqual(registry.all.map(\.descriptor.deviceId), ["s24", "pad", "tab"])
    }

    func testReconnectingDeviceReturnsItsStaleSession() {
        registry.register(device(a, id: "pad", role: .peer))
        let stale = registry.register(device(b, id: "pad", role: .peer, at: 5))
        XCTAssertEqual(stale, [a.id])
        XCTAssertNil(registry.device(for: a.id))
        XCTAssertEqual(registry.all.count, 1)
    }

    func testOnlyOnePrimary() {
        registry.register(device(a, id: "s24", role: .primary))
        registry.register(device(b, id: "pad", role: .primary))
        XCTAssertEqual(registry.device(for: a.id)?.role, .peer)
        XCTAssertEqual(registry.device(for: b.id)?.role, .primary)
    }

    func testSessionsWithCapabilityExcludeTheSource() {
        registry.register(device(a, id: "s24", role: .primary))
        registry.register(device(b, id: "pad", role: .peer))
        XCTAssertEqual(Set(registry.sessions(with: .clipboardText, excluding: a.id)), [b.id])
        XCTAssertEqual(Set(registry.sessions(with: .clipboardText)), [a.id, b.id])
    }

    func testConcurrentAccessIsSafe() {
        let sockets = (0..<50).map { FakeSocket("s\($0)") }
        DispatchQueue.concurrentPerform(iterations: sockets.count) { index in
            registry.register(device(sockets[index], id: "d\(index)", role: .peer))
            _ = registry.all
            if index.isMultiple(of: 2) { registry.remove(sockets[index].id) }
        }
        XCTAssertEqual(registry.all.count, 25)
    }
}
