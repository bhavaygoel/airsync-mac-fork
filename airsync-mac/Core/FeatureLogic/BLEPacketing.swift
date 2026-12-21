//
//  BLEPacketing.swift
//  airsync-mac
//
//  Splits a Bluetooth LE message into packets and puts it back together, in the format both apps
//  already use: `[index: UInt16 BE][total: UInt16 BE][payload]`. Pure logic.
//
//  Fork changes over upstream's BLEChunkUtil: a size limit, header checks, and reassembly that
//  starts over on each new message so one lost packet can't jam a characteristic.
//

import Foundation

enum BLEPacketing {
    static let headerSize = 4

    /// Largest message either side sends or accepts. Bluetooth is for short text, not files.
    static let maxMessageBytes = 64 * 1024

    /// Packets for `message`, each at most `maxPacketLength` bytes (CoreBluetooth's
    /// `maximumWriteValueLength`, which already leaves out the ATT header). Empty when the message
    /// is empty, too large, or the packet length leaves no room for data.
    static func split(_ message: Data, maxPacketLength: Int) -> [Data] {
        let payloadSize = maxPacketLength - headerSize
        guard !message.isEmpty, message.count <= maxMessageBytes, payloadSize > 0 else { return [] }
        let total = (message.count + payloadSize - 1) / payloadSize
        let bytes = [UInt8](message)
        return (0..<total).map { index in
            let start = index * payloadSize
            let end = min(start + payloadSize, bytes.count)
            var packet = Data(capacity: headerSize + end - start)
            packet.append(contentsOf: [UInt8(index >> 8), UInt8(index & 0xFF), UInt8(total >> 8), UInt8(total & 0xFF)])
            packet.append(contentsOf: bytes[start..<end])
            return packet
        }
    }
}

/// Collects the packets of one message on one characteristic.
struct BLEMessageAssembler {
    private let maxBytes: Int
    private var total = 0
    private var byteCount = 0
    private var parts: [Int: Data] = [:]

    init(maxBytes: Int = BLEPacketing.maxMessageBytes) {
        self.maxBytes = maxBytes
    }

    /// Returns the whole message when `packet` completes it, otherwise nil.
    mutating func accept(_ packet: Data) -> Data? {
        let bytes = [UInt8](packet)
        guard bytes.count >= BLEPacketing.headerSize else { return nil }
        let index = Int(bytes[0]) << 8 | Int(bytes[1])
        let count = Int(bytes[2]) << 8 | Int(bytes[3])
        guard count > 0, index < count else {
            reset()
            return nil
        }
        if index == 0 || count != total {
            reset()
            total = count
        }
        let payload = Data(bytes[BLEPacketing.headerSize...])
        if let previous = parts.updateValue(payload, forKey: index) {
            byteCount -= previous.count
        }
        byteCount += payload.count
        guard byteCount <= maxBytes else {
            reset()
            return nil
        }
        guard parts.count == total else { return nil }

        var message = Data(capacity: byteCount)
        for i in 0..<total {
            guard let part = parts[i] else {
                reset()
                return nil
            }
            message.append(part)
        }
        reset()
        return message
    }

    mutating func reset() {
        total = 0
        byteCount = 0
        parts.removeAll()
    }
}
