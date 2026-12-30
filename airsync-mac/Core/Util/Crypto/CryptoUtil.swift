//
//  CryptoUtil.swift
//  AirSync
//
//  Created by Sameera Sandakelum on 2025-08-08.
//

import CryptoKit
import SwiftUI

func generateSymmetricKey() -> String {
    let key = SymmetricKey(size: .bits256)
    let keyData = key.withUnsafeBytes { Data($0) }
    return keyData.base64EncodedString()
}

func sha256(_ input: String) -> String {
    let data = Data(input.utf8)
    let hash = SHA256.hash(data: data)
    return hash.compactMap { String(format: "%02x", $0) }.joined()
}
