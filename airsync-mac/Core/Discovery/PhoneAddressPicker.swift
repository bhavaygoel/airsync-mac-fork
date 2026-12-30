//
//  PhoneAddressPicker.swift
//  airsync-mac
//
//  Fork: the phone's announced Wi-Fi addresses, best first for this Mac's networks
//  (PhoneAddressOrder). Replaces taking the first element of an unordered set.
//

import Foundation

enum PhoneAddressPicker {
    static func wifiAddresses(_ ips: Set<String>) -> [String] {
        let candidates = ips.filter { $0 != "Bluetooth LE" && $0 != "Nearby" && !$0.isEmpty }.sorted()
        return PhoneAddressOrder.ordered(candidates, macAdapters: WebSocketServer.shared.getAvailableNetworkAdapters())
    }

    static func best(_ ips: Set<String>) -> String? { wifiAddresses(ips).first }
}
