//
//  DirectFileSender.swift
//  AirSync fork
//
//  Sends files to the main phone over the AirSync connection when Quick Share can't see it
//  (DirectFiles.swift, DOCUMENTATION.md section 27). One file at a time, a few chunks in flight,
//  and the phone checks size and SHA-256 before it saves the file.
//

import Foundation
import Combine
import CryptoKit
import UniformTypeIdentifiers

final class DirectFileSender: ObservableObject {
    static let shared = DirectFileSender()

    enum State: Equatable {
        case idle
        case sending(fileName: String, fileNumber: Int, fileCount: Int, progress: Double)
        case sent(fileCount: Int)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    /// No reply from the phone for this long ends the transfer.
    private static let replyTimeout: TimeInterval = 20

    private final class Transfer {
        let id = UUID().uuidString
        let url: URL
        let name: String
        let handle: FileHandle
        let size: Int64
        let chunkCount: Int
        var nextIndex = 0
        var lastAcked = -1
        var hasher = SHA256()
        var ready = false
        var doneSent = false

        init(url: URL, name: String, handle: FileHandle, size: Int64) {
            self.url = url
            self.name = name
            self.handle = handle
            self.size = size
            self.chunkCount = DirectFiles.chunkCount(size: size)
        }
    }

    private var pending: [URL] = []
    private var allURLs: [URL] = []
    private var fileCount = 0
    private var current: Transfer?
    private var session: SessionID?
    private var timeout: DispatchWorkItem?

    private init() {}

    /// The main phone's session, when it is connected over Wi-Fi and takes files this way.
    var targetSession: SessionID? {
        WebSocketServer.shared.connectedDevices.first {
            $0.role == .primary && $0.descriptor.capabilities.contains(.directFiles)
        }?.session
    }

    var isAvailable: Bool { targetSession != nil }

    var isBusy: Bool {
        if case .sending = state { return true }
        return false
    }

    /// Starts sending `urls` in order. Returns false when the phone can't take them now.
    @discardableResult
    func send(urls: [URL]) -> Bool {
        guard !isBusy, !urls.isEmpty, let session = targetSession else { return false }
        self.session = session
        allURLs = urls
        pending = urls
        fileCount = urls.count
        startNext()
        return true
    }

    /// Stops the transfer and tells the phone to throw away what it has.
    func cancel() {
        if let transfer = current { sendCommand(.fileCancel(id: transfer.id)) }
        finish(with: .idle)
    }

    /// Back to idle after the user has seen the result.
    func dismiss() {
        guard !isBusy else { return }
        state = .idle
    }

    func handle(_ reply: DirectFiles.Reply) {
        guard let transfer = current, reply.id == transfer.id else { return }
        armTimeout()
        switch reply.status {
        case .ready:
            transfer.ready = true
            pump(transfer)
        case .ack:
            guard let index = reply.index, index == transfer.lastAcked + 1 else { return }
            transfer.lastAcked = index
            pump(transfer)
        case .saved:
            try? transfer.handle.close()
            current = nil
            startNext()
        case .failed:
            let reason = reply.reason.map { ": \($0)" } ?? ""
            finish(with: .failed("The phone couldn't save \(transfer.name)\(reason)"))
        }
    }

    // MARK: - Private

    private func startNext() {
        guard !pending.isEmpty else {
            finish(with: .sent(fileCount: fileCount))
            return
        }
        let url = pending.removeFirst()
        let number = fileCount - pending.count
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]),
              values.isDirectory != true, let size = values.fileSize.map(Int64.init) else {
            finish(with: .failed("\(url.lastPathComponent) is a folder or can't be read. Folders aren't sent this way."))
            return
        }
        guard size <= DirectFiles.maxFileBytes else {
            finish(with: .failed("\(url.lastPathComponent) is over 1 GB, too big to send this way."))
            return
        }
        guard let name = DirectFiles.safeName(url.lastPathComponent),
              let handle = try? FileHandle(forReadingFrom: url) else {
            finish(with: .failed("\(url.lastPathComponent) can't be read."))
            return
        }
        let transfer = Transfer(url: url, name: name, handle: handle, size: size)
        current = transfer
        state = .sending(fileName: name, fileNumber: number, fileCount: fileCount, progress: 0)
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        guard sendCommand(.fileOffer(.init(id: transfer.id, name: name, size: size, mimeType: mime))) else {
            finish(with: .failed("The phone isn't connected over Wi-Fi any more."))
            return
        }
        armTimeout()
    }

    /// Keeps up to `DirectFiles.window` chunks in flight, then sends the checksum.
    private func pump(_ transfer: Transfer) {
        guard transfer.ready, !transfer.doneSent else { return }
        while transfer.nextIndex < transfer.chunkCount,
              transfer.nextIndex - (transfer.lastAcked + 1) < DirectFiles.window {
            guard let data = try? transfer.handle.read(upToCount: DirectFiles.chunkBytes), !data.isEmpty else {
                cancelWith("\(transfer.name) changed while it was being sent.")
                return
            }
            transfer.hasher.update(data: data)
            guard sendCommand(.fileChunk(id: transfer.id, index: transfer.nextIndex, data: data)) else {
                cancelWith("The phone isn't connected over Wi-Fi any more.")
                return
            }
            transfer.nextIndex += 1
        }
        let done = transfer.chunkCount == 0 ? 0 : Double(transfer.lastAcked + 1) / Double(transfer.chunkCount)
        if case .sending(let name, let number, let count, _) = state {
            state = .sending(fileName: name, fileNumber: number, fileCount: count, progress: done)
        }
        if transfer.lastAcked + 1 == transfer.chunkCount {
            let digest = transfer.hasher.finalize().map { String(format: "%02x", $0) }.joined()
            transfer.doneSent = true
            guard sendCommand(.fileDone(id: transfer.id, sha256Hex: digest)) else {
                cancelWith("The phone isn't connected over Wi-Fi any more.")
                return
            }
        }
    }

    @discardableResult
    private func sendCommand(_ command: MacToDeviceCommand) -> Bool {
        guard let session, let hub = WebSocketServer.shared.peerHub else { return false }
        return hub.send(command, to: session)
    }

    private func cancelWith(_ message: String) {
        if let transfer = current { sendCommand(.fileCancel(id: transfer.id)) }
        finish(with: .failed(message))
    }

    private func armTimeout() {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isBusy else { return }
            self.cancelWith("The phone stopped answering.")
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.replyTimeout, execute: work)
    }

    private func finish(with newState: State) {
        timeout?.cancel()
        timeout = nil
        if let transfer = current { try? transfer.handle.close() }
        current = nil
        pending = []
        session = nil
        // Copies staged for Quick Share by the share menu are ours to remove now.
        for url in allURLs where url.pathComponents.contains("AirSyncShares") {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        allURLs = []
        state = newState
    }
}
