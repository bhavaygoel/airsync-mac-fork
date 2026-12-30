//
//  PairingKeyStore.swift
//  airsync-mac
//
//  Fork: where the pairing key is kept. Upstream wrote it to the app's settings file, which any
//  program the user runs can read; whoever has the key can pose as the Mac or a phone. It now
//  lives in the Keychain, and a key an earlier version left in the settings is moved there.
//
//  The Keychain can say no: this app is self-compiled, so to macOS every new build is another
//  app, and it asks the user first. "No" must never look like "no key yet", because a new key
//  would mean pairing every device again. Pure logic.
//

import Foundation

enum StoredSecret: Equatable {
    case value(String)
    case missing
    /// It may be there, but the user or macOS didn't allow reading it.
    case denied
}

protocol SecretStore {
    func read() -> StoredSecret
    /// Replaces what is stored. False when it wasn't stored.
    func write(_ value: String) -> Bool
}

protocol RemovableSecretStore: SecretStore {
    func remove()
}

struct PairingKeyStore {
    enum Loaded: Equatable {
        case key(Data)
        case denied
    }

    private let secure: SecretStore
    /// The settings file, where earlier versions kept the key.
    private let settings: RemovableSecretStore
    private let generate: () -> Data

    init(secure: SecretStore, settings: RemovableSecretStore, generate: @escaping () -> Data) {
        self.secure = secure
        self.settings = settings
        self.generate = generate
    }

    /// The pairing key; the first time, a new one.
    func load() -> Loaded {
        // A key in the settings is the newest one: it leaves them only once the Keychain has it.
        if let key = Self.key(settings.read()) {
            save(key)
            return .key(key)
        }
        let stored = secure.read()
        if stored == .denied { return .denied }
        return .key(Self.key(stored) ?? replace())
    }

    /// Throws the key away and makes a new one, so every device has to pair again.
    @discardableResult
    func replace() -> Data {
        let key = generate()
        save(key)
        return key
    }

    /// Without a working Keychain the key stays in the settings, as before: the pairing survives.
    private func save(_ key: Data) {
        let text = key.base64EncodedString()
        if secure.write(text), secure.read() == .value(text) {
            settings.remove()
        } else {
            _ = settings.write(text)
        }
    }

    private static func key(_ stored: StoredSecret) -> Data? {
        guard case .value(let text) = stored, let data = Data(base64Encoded: text), data.count == 32 else { return nil }
        return data
    }
}
