//
//  PairingKeychain.swift
//  airsync-mac
//
//  Fork: the pairing key's two places, the Keychain and the settings file it used to be in, and
//  what the user sees when macOS doesn't let the app read it. Decisions are in PairingKeyStore.
//

import AppKit
import Foundation
import Security

extension PairingKeyStore {
    static func forThisMac(generate: @escaping () -> Data) -> PairingKeyStore {
        PairingKeyStore(secure: KeychainSecret(account: "pairing-key"),
                        settings: SettingsSecret(key: "encryptionKey"),
                        generate: generate)
    }
}

/// One item in the user's login Keychain. It never leaves this Mac (no iCloud, no device migration).
struct KeychainSecret: SecretStore {
    private let query: [String: Any]

    init(account: String, service: String = "com.bhavaygoel.airsync-fork.pairing") {
        query = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// May wait for the user: macOS asks for the Mac's password when another build stored the item.
    func read() -> StoredSecret {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else { return .missing }
            return .value(value)
        case errSecItemNotFound:
            return .missing
        default:
            print("[keychain] Couldn't read the pairing key: \(status)")
            return .denied
        }
    }

    /// Updates the item when there is one: macOS lets a new build do that, but not delete an item
    /// that another build stored.
    func write(_ value: String) -> Bool {
        let content: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query as CFDictionary, content as CFDictionary)
        if status == errSecItemNotFound {
            let attributes = query.merging(content) { $1 }.merging([
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                kSecAttrLabel as String: "AirSync pairing key",
            ]) { $1 }
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        if status != errSecSuccess { print("[keychain] Couldn't store the pairing key: \(status)") }
        return status == errSecSuccess
    }
}

struct SettingsSecret: RemovableSecretStore {
    let key: String

    func read() -> StoredSecret {
        UserDefaults.standard.string(forKey: key).map(StoredSecret.value) ?? .missing
    }

    func write(_ value: String) -> Bool {
        UserDefaults.standard.set(value, forKey: key)
        return true
    }

    func remove() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

enum PairingKeyAlert {
    /// Asks what to do after macOS refused. True: try again.
    static func shouldTryAgain() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "AirSync couldn't read its pairing key"
        alert.informativeText = """
        macOS asks after each new version of AirSync. Enter your Mac's password and choose Always Allow. \
        Without the key no device can connect.
        """
        alert.addButton(withTitle: "Try Again")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
