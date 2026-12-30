import XCTest
@testable import FeatureLogic

final class PairingKeyStoreTests: XCTestCase {
    private final class FakeStore: RemovableSecretStore {
        var stored: StoredSecret
        var acceptsWrites = true
        init(_ stored: StoredSecret = .missing) { self.stored = stored }

        func read() -> StoredSecret { stored }
        func write(_ value: String) -> Bool {
            guard acceptsWrites else { return false }
            stored = .value(value)
            return true
        }
        func remove() { stored = .missing }
    }

    private let old = Data(repeating: 1, count: 32)
    private let new = Data(repeating: 2, count: 32)
    private var generated = 0

    private func store(_ keychain: FakeStore, _ settings: FakeStore) -> PairingKeyStore {
        PairingKeyStore(secure: keychain, settings: settings) { [unowned self] in
            generated += 1
            return new
        }
    }

    private func text(_ key: Data) -> StoredSecret { .value(key.base64EncodedString()) }

    func testAKeyFromAnEarlierVersionMovesAndTheOldCopyIsRemoved() {
        let keychain = FakeStore(), settings = FakeStore(text(old))
        XCTAssertEqual(store(keychain, settings).load(), .key(old))
        XCTAssertEqual(keychain.stored, text(old))
        XCTAssertEqual(settings.stored, .missing)
        XCTAssertEqual(store(keychain, settings).load(), .key(old), "the next start reads the Keychain")
        XCTAssertEqual(generated, 0)
    }

    func testMakesAKeyOnlyWhenThereIsNone() {
        let keychain = FakeStore(), settings = FakeStore()
        XCTAssertEqual(store(keychain, settings).load(), .key(new))
        XCTAssertEqual(store(keychain, settings).load(), .key(new))
        XCTAssertEqual(generated, 1)
        XCTAssertEqual(settings.stored, .missing)
    }

    func testADeniedReadIsNotTakenForAMissingKey() {
        let keychain = FakeStore(.denied), settings = FakeStore()
        XCTAssertEqual(store(keychain, settings).load(), .denied)
        XCTAssertEqual(keychain.stored, .denied, "nothing is overwritten")
        XCTAssertEqual(settings.stored, .missing)
        XCTAssertEqual(generated, 0)
    }

    func testTheKeyStaysInTheSettingsWhenTheKeychainDoesNotTakeIt() {
        let keychain = FakeStore(), settings = FakeStore(text(old))
        keychain.acceptsWrites = false
        XCTAssertEqual(store(keychain, settings).load(), .key(old))
        XCTAssertEqual(settings.stored, text(old))
    }

    func testANewKeyWinsOverAnOlderOneTheKeychainWouldNotGiveUp() {
        let keychain = FakeStore(text(old)), settings = FakeStore()
        keychain.acceptsWrites = false
        XCTAssertEqual(store(keychain, settings).replace(), new)
        XCTAssertEqual(store(keychain, settings).load(), .key(new))
    }

    func testAResetAfterARefusalWorksAtOnceAndMovesOnceAllowed() {
        // macOS lets a new build overwrite the item, yet still asks before that build may read it.
        final class Guarded: SecretStore {
            var value: String?
            var allowed = false
            func read() -> StoredSecret { allowed ? value.map(StoredSecret.value) ?? .missing : .denied }
            func write(_ value: String) -> Bool { self.value = value; return true }
        }
        let keychain = Guarded(), settings = FakeStore()
        keychain.value = old.base64EncodedString()
        let store = PairingKeyStore(secure: keychain, settings: settings) { [new] in new }
        XCTAssertEqual(store.load(), .denied)
        XCTAssertEqual(store.replace(), new)
        XCTAssertEqual(store.load(), .key(new), "kept in the settings until the Keychain can be read")
        keychain.allowed = true
        XCTAssertEqual(store.load(), .key(new))
        XCTAssertEqual(settings.stored, .missing)
    }

    func testReplacingTheKeyLeavesNoOldCopy() {
        let keychain = FakeStore(text(old)), settings = FakeStore(text(old))
        store(keychain, settings).replace()
        XCTAssertEqual(keychain.stored, text(new))
        XCTAssertEqual(settings.stored, .missing)
    }

    func testDamagedValuesAreNoKey() {
        let keychain = FakeStore(.value("AAEC")), settings = FakeStore(.value("not base64!"))
        XCTAssertEqual(store(keychain, settings).load(), .key(new))
    }
}
