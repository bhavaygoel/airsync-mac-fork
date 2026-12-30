//
//  CallAudio.swift
//  airsync-mac
//
//  Fork: the phone call's audio on the Mac (DOCUMENTATION.md, "Call audio on the Mac"). A TCP connection the
//  phone opens to the Mac carries packets of [u16 length][AES-256-GCM ciphertext and tag]. The
//  key is new for every stream. The nonce is the direction and a counter both ends keep
//  themselves, so a packet that is altered, repeated, dropped or moved fails to open.
//
//  Pure logic; the Mac app uses CryptoKit and the Linux tests use swift-crypto (same API).
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

nonisolated enum CallAudio {
    static let sampleRate = 16_000
    /// 20 ms of 16-bit mono audio.
    static let frameBytes = sampleRate / 50 * 2
    static let tagBytes = 16
    static let maxPacketBytes = 4096
    /// The phone's first packet, which shows the Mac it holds this stream's key.
    static let hello = Data("AirSync call 1".utf8)

    static let startType = "callAudioStart"
    static let stopType = "callAudioStop"
    static let stateType = "callAudioState"
    static let dialType = "callDial"

    /// Digits with an optional leading `+`, or nil. `*` and `#` make carrier codes that can, for
    /// example, forward your calls to someone else, so the Mac never sends them (the phone checks too).
    static func dialNumber(_ text: String) -> String? {
        let number = text.filter { !" ().-".contains($0) && !$0.isWhitespace }
        let digits = number.hasPrefix("+") ? number.dropFirst() : number[...]
        guard (3...15).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return number
    }

    enum Direction: UInt8 {
        case macToPhone = 1
        case phoneToMac = 2
    }

    /// Why call audio is off, as the phone reports it or as the Mac found out.
    enum Failure: String, Equatable {
        case noShizuku, noCall, noConnection, noAudio, ended
        case microphoneDenied, noAnswer, macAudio

        var message: String {
            switch self {
            case .noShizuku: "Start Shizuku on the phone and allow AirSync"
            case .noCall: "The phone has no active call"
            case .noConnection: "The phone couldn't connect. Both need the same Wi-Fi or hotspot"
            case .noAudio: "The phone couldn't open the call's audio"
            case .ended: "Call audio ended"
            case .microphoneDenied: "Allow the microphone in System Settings › Privacy & Security"
            case .noAnswer: "The phone didn't answer"
            case .macAudio: "This Mac's microphone or speakers couldn't be used"
            }
        }
    }

    /// Audio is on the Mac, but the phone couldn't mute its own microphone.
    static func phoneMicStaysOn(fields: [String: Any]) -> Bool {
        fields["on"] as? Bool == true && fields["phoneMicOn"] as? Bool == true
    }

    /// The phone's `callAudioState`; nil when it isn't one. `failure` is nil while audio is on.
    static func phoneState(fields: [String: Any]) -> (on: Bool, failure: Failure?)? {
        guard let on = fields["on"] as? Bool else { return nil }
        if on { return (true, nil) }
        return (false, (fields["reason"] as? String).flatMap(Failure.init(rawValue:)) ?? .ended)
    }
}

/// Seals one direction's packets in order.
nonisolated struct CallAudioSealer {
    private let key: SymmetricKey
    private let direction: CallAudio.Direction
    private var counter: UInt64 = 0

    init(key: SymmetricKey, direction: CallAudio.Direction) {
        self.key = key
        self.direction = direction
    }

    /// The whole packet, length prefix included; nil when it is too large to send.
    mutating func seal(_ plain: Data) -> Data? {
        guard plain.count + CallAudio.tagBytes <= CallAudio.maxPacketBytes,
              let nonce = callAudioNonce(direction, counter),
              let box = try? AES.GCM.seal(plain, using: key, nonce: nonce) else { return nil }
        counter += 1
        let length = box.ciphertext.count + box.tag.count
        var packet = Data([UInt8(length >> 8), UInt8(length & 0xff)])
        packet.append(box.ciphertext)
        packet.append(box.tag)
        return packet
    }
}

/// Opens one direction's packets in order. After any failure the stream must be closed.
nonisolated struct CallAudioOpener {
    private let key: SymmetricKey
    private let direction: CallAudio.Direction
    private var counter: UInt64 = 0

    init(key: SymmetricKey, direction: CallAudio.Direction) {
        self.key = key
        self.direction = direction
    }

    /// `sealed` is one packet without its length prefix.
    mutating func open(_ sealed: Data) -> Data? {
        guard sealed.count >= CallAudio.tagBytes,
              let nonce = callAudioNonce(direction, counter),
              let box = try? AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: sealed.dropLast(CallAudio.tagBytes),
                tag: sealed.suffix(CallAudio.tagBytes)),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        counter += 1
        return plain
    }
}

private nonisolated func callAudioNonce(_ direction: CallAudio.Direction, _ counter: UInt64) -> AES.GCM.Nonce? {
    var bytes = Data([0, 0, 0, direction.rawValue])
    withUnsafeBytes(of: counter.bigEndian) { bytes.append(contentsOf: $0) }
    return try? AES.GCM.Nonce(data: bytes)
}

/// Cuts the TCP byte stream back into packets.
nonisolated struct CallAudioPacketReader {
    private var buffer = Data()

    /// The complete packets now available, without length prefixes; nil on a bad length.
    mutating func append(_ data: Data) -> [Data]? {
        buffer.append(data)
        var packets: [Data] = []
        while buffer.count >= 2 {
            let start = buffer.startIndex
            let length = Int(buffer[start]) << 8 | Int(buffer[start + 1])
            guard (CallAudio.tagBytes...CallAudio.maxPacketBytes).contains(length) else { return nil }
            guard buffer.count >= 2 + length else { break }
            packets.append(Data(buffer[(start + 2)..<(start + 2 + length)]))
            buffer = Data(buffer.dropFirst(2 + length))
        }
        return packets
    }
}

/// Collects microphone audio of any length into whole frames.
nonisolated struct CallAudioFramer {
    private var buffer = Data()

    mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while buffer.count >= CallAudio.frameBytes {
            frames.append(Data(buffer.prefix(CallAudio.frameBytes)))
            buffer = Data(buffer.dropFirst(CallAudio.frameBytes))
        }
        return frames
    }
}

/// Audio waiting to be played. It holds only a little, so that after the network stalls the call
/// catches up instead of staying behind: the oldest samples are dropped first.
nonisolated struct CallAudioPlayout {
    private var samples: [Int16] = []
    private let capacity: Int

    /// The default holds 200 ms.
    init(capacity: Int = CallAudio.sampleRate / 5) {
        self.capacity = capacity
    }

    mutating func write(_ frame: Data) {
        var index = frame.startIndex
        while index + 1 < frame.endIndex {
            samples.append(Int16(bitPattern: UInt16(frame[index]) | UInt16(frame[index + 1]) << 8))
            index += 2
        }
        if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
    }

    /// Exactly `count` samples, with silence when the audio hasn't arrived.
    mutating func read(_ count: Int) -> [Int16] {
        let taken = min(count, samples.count)
        var result = Array(samples.prefix(taken))
        samples.removeFirst(taken)
        result.append(contentsOf: repeatElement(0, count: count - taken))
        return result
    }
}

/// Counts a stretch of 16-bit audio for the log: how much passed and how loud it got. It keeps no
/// audio, so "nothing arrived", "silence arrived" and "sound arrived" can be told apart.
nonisolated struct CallAudioMeter {
    private var samples = 0
    private var peak = 0

    mutating func add(_ values: [Int16]) {
        samples += values.count
        for value in values { peak = max(peak, abs(Int(value))) }
    }

    /// 16-bit little-endian audio, as it travels.
    mutating func add(_ data: Data) {
        var index = data.startIndex
        while index + 1 < data.endIndex {
            let value = Int16(bitPattern: UInt16(data[index]) | UInt16(data[index + 1]) << 8)
            peak = max(peak, abs(Int(value)))
            samples += 1
            index += 2
        }
    }

    /// What has passed since the last call, such as "2.0 s, peak -12 dB".
    mutating func take() -> String {
        defer { self = CallAudioMeter() }
        guard samples > 0 else { return "nothing" }
        let tenths = samples * 10 / CallAudio.sampleRate
        let level = peak == 0 ? "silent" : "peak \(Int((20 * log10(Double(peak) / 32768)).rounded())) dB"
        return "\(tenths / 10).\(tenths % 10) s, \(level)"
    }
}

/// When the Mac should carry the call's audio: the user asked for it (by answering on the Mac, or
/// with the button) and the phone is in the call.
nonisolated struct CallAudioPolicy {
    enum Action: Equatable { case start, stop, nothing }
    enum Call { case ringing, talking, over }

    private(set) var wanted = false
    private(set) var running = false
    private var talking = false

    mutating func userWantsMac() -> Action {
        wanted = true
        return evaluate()
    }

    mutating func userWantsPhone() -> Action {
        wanted = false
        return evaluate()
    }

    mutating func callChanged(to call: Call) -> Action {
        switch call {
        case .ringing:
            break
        case .talking:
            talking = true
        case .over:
            talking = false
            wanted = false
        }
        return evaluate()
    }

    /// A dialled call never started, so a later call mustn't come to the Mac on its own.
    mutating func userStoppedWaiting() {
        if !running { wanted = false }
    }

    /// The stream failed or the phone ended it; nothing restarts until the user asks again.
    mutating func streamEnded() {
        running = false
        wanted = false
    }

    private mutating func evaluate() -> Action {
        if wanted && talking && !running {
            running = true
            return .start
        }
        if running && !(wanted && talking) {
            running = false
            return .stop
        }
        return .nothing
    }
}

/// What the call window shows about the audio.
nonisolated enum CallAudioStatus: Equatable {
    case off, connecting, on
    case failed(CallAudio.Failure)
}
