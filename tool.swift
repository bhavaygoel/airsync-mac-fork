import Foundation
import Security
let build = "BUILD_MARK"
SecKeychainSetUserInteractionAllowed(false)
let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "test.pairing", kSecAttrAccount as String: "key"]
func text(_ s: OSStatus) -> String { "\(s) \(SecCopyErrorMessageString(s, nil) as String? ?? "")" }
switch CommandLine.arguments[1] {
case "add": print(build, "add", text(SecItemAdd(base.merging([kSecValueData as String: Data("secret".utf8)]) { $1 } as CFDictionary, nil)))
case "read":
    var out: CFTypeRef?
    let s = SecItemCopyMatching(base.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &out)
    print(build, "read", text(s), (out as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "-")
case "exists": print(build, "exists", text(SecItemCopyMatching(base as CFDictionary, nil)))
case "update": print(build, "update", text(SecItemUpdate(base as CFDictionary, [kSecValueData as String: Data("new".utf8)] as CFDictionary)))
case "delete": print(build, "delete", text(SecItemDelete(base as CFDictionary)))
default: break
}
