//
//  CallAudioLink.swift
//  airsync-mac
//
//  Fork: the Mac's end of one call audio stream. It listens on a port of its own for the phone,
//  and takes only a connection whose first packet opens with this stream's key, so another
//  machine on the network can neither hear the microphone nor speak into the call.
//

import CryptoKit
import Foundation
import Network

nonisolated final class CallAudioLink: @unchecked Sendable {
    struct Events: Sendable {
        /// The port the phone should connect to.
        var listening: @Sendable (UInt16) -> Void
        var connected: @Sendable () -> Void
        var audio: @Sendable (Data) -> Void
        var closed: @Sendable () -> Void
    }

    private let key: SymmetricKey
    private let events: Events
    private let queue = DispatchQueue(label: "call-audio-link")

    // Everything below is used on `queue` only.
    private var listener: NWListener?
    private var candidates: [NWConnection] = []
    private var connection: NWConnection?
    private var sealer: CallAudioSealer
    private var unsent = 0
    private var finished = false

    private static let maxCandidates = 4
    private static let helloTimeout: TimeInterval = 5
    /// 100 ms. Past this the network is stalled, and old speech is worth less than new.
    private static let maxUnsent = 5

    init(key: SymmetricKey, events: Events) {
        self.key = key
        self.events = events
        sealer = CallAudioSealer(key: key, direction: .macToPhone)
    }

    func start() {
        queue.async { self.listen() }
    }

    func send(_ frame: Data) {
        queue.async {
            guard let connection = self.connection, self.unsent < Self.maxUnsent,
                  let packet = self.sealer.seal(frame) else { return }
            self.unsent += 1
            connection.send(content: packet, completion: .contentProcessed { [weak self] error in
                self?.unsent -= 1
                if error != nil { self?.finish() }
            })
        }
    }

    /// Closes everything without reporting `closed`.
    func stop() {
        queue.async {
            self.finished = true
            self.tearDown()
        }
    }

    private func listen() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        guard !finished, let listener = try? NWListener(using: NWParameters(tls: nil, tcp: tcp)) else {
            finish()
            return
        }
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            switch state {
            case .ready:
                if let port = listener?.port?.rawValue { self?.events.listening(port) }
            case .failed:
                self?.finish()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] in self?.consider($0) }
        listener.start(queue: queue)
    }

    private func consider(_ candidate: NWConnection) {
        guard connection == nil, candidates.count < Self.maxCandidates else {
            candidate.cancel()
            return
        }
        candidates.append(candidate)
        candidate.start(queue: queue)
        receive(candidate, reader: CallAudioPacketReader(),
                opener: CallAudioOpener(key: key, direction: .phoneToMac))
        queue.asyncAfter(deadline: .now() + Self.helloTimeout) { [weak self] in
            guard let self, self.connection !== candidate else { return }
            self.drop(candidate)
        }
    }

    private func drop(_ candidate: NWConnection) {
        candidate.cancel()
        candidates.removeAll { $0 === candidate }
    }

    private func receive(_ source: NWConnection, reader: CallAudioPacketReader, opener: CallAudioOpener) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.finished else { return }
            var reader = reader
            var opener = opener
            guard let packets = reader.append(data ?? Data()) else { return self.reject(source) }
            for packet in packets {
                guard let plain = opener.open(packet) else { return self.reject(source) }
                if self.connection === source {
                    self.events.audio(plain)
                } else if self.connection == nil, plain == CallAudio.hello {
                    self.adopt(source)
                } else {
                    return self.reject(source)
                }
            }
            if isComplete || error != nil { return self.reject(source) }
            self.receive(source, reader: reader, opener: opener)
        }
    }

    private func adopt(_ phone: NWConnection) {
        connection = phone
        candidates.filter { $0 !== phone }.forEach { $0.cancel() }
        candidates = []
        listener?.cancel()
        listener = nil
        events.connected()
    }

    /// A bad or ended connection. It ends the stream only if it was the phone's.
    private func reject(_ source: NWConnection) {
        if connection === source {
            finish()
        } else {
            drop(source)
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        tearDown()
        events.closed()
    }

    private func tearDown() {
        listener?.cancel()
        listener = nil
        candidates.forEach { $0.cancel() }
        candidates = []
        connection?.cancel()
        connection = nil
    }
}
