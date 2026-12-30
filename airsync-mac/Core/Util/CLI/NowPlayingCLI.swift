//
//  NowPlayingAccessibility.swift
//  AirSync
//
//  Created by Sameera Sandakelum on 2025-09-17.
//

import Foundation

class NowPlayingCLI {
    static let shared = NowPlayingCLI()

    // Potential fallback paths for Apple Silicon and Intel Homebrew
    static let possibleMediaControlPaths = [
        "/opt/homebrew/bin/media-control", // Apple Silicon Homebrew
        "/usr/local/bin/media-control"     // Intel Homebrew
    ]

    // Cache resolved path to avoid repeated lookups
    private var cachedPath: String?

    private init() {}

    private func resolveBinaryPath() -> String? {
        if let cachedPath { return cachedPath }
        if let path = findExecutable(named: "media-control", fallbackPaths: NowPlayingCLI.possibleMediaControlPaths) {
            cachedPath = path
            return path
        }
        return nil
    }

    // MARK: - Local binary finder
    private func findExecutable(named name: String, fallbackPaths: [String]) -> String? {
        for path in fallbackPaths {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }

        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
        let dirs = envPath.components(separatedBy: ":")
        for dir in dirs {
            let fullPath = (dir as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: fullPath) {
                return fullPath
            }
        }
        return nil
    }

    private var streamProcess: Process?
    private var streamPipe: Pipe?
    private var onUpdateHandler: ((NowPlayingInfo?) -> Void)?
    /// Fork: whether media-control is installed. Looked up again each time while it's missing,
    /// so installing it takes effect without restarting the app.
    var isHelperInstalled: Bool { resolveBinaryPath() != nil }

    /// Fork: after the user installs media-control, starts the stream if one was wanted.
    func recheckHelper() {
        guard isHelperInstalled, isStreamingActive, streamProcess == nil else { return }
        retryCount = 0
        launchStreamProcess()
    }

    private var isStreamingActive = false
    private var retryCount = 0
    /// The one relaunch waiting to run. Every device change starts streaming again; without this
    /// each start with media-control missing added another endless chain of retries.
    private var pendingRelaunch: DispatchWorkItem?

    private func relaunch(after delay: TimeInterval) {
        pendingRelaunch?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.launchStreamProcess() }
        pendingRelaunch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // Fork: the stream's bytes arrive on a file-handle queue while the main thread starts and stops
    // the process. Both used to touch one buffer, which crashed the app when a reconnect restarted
    // the stream mid-line. The buffer now lives only on `streamQueue`, and each process gets a
    // generation number so bytes from a stopped process are dropped.
    private let streamQueue = DispatchQueue(label: "airsync.now-playing.stream")
    private var lineBuffer = Data() // only on streamQueue
    private let generationLock = NSLock()
    private var _streamGeneration = 0
    private var streamGeneration: Int {
        get { generationLock.lock(); defer { generationLock.unlock() }; return _streamGeneration }
        set { generationLock.lock(); _streamGeneration = newValue; generationLock.unlock() }
    }

    func startStreaming(onUpdate: @escaping (NowPlayingInfo?) -> Void) {
        self.onUpdateHandler = onUpdate
        // Fork: every change of the connected device calls this; a running stream is kept rather
        // than killed and started again.
        if isStreamingActive, let process = streamProcess, process.isRunning { return }
        self.isStreamingActive = true
        self.retryCount = 0
        launchStreamProcess()
    }

    func stopStreaming() {
        self.isStreamingActive = false
        self.retryCount = 0
        self.onUpdateHandler = nil
        pendingRelaunch?.cancel()
        pendingRelaunch = nil
        terminateStreamProcess()
    }

    func resetRetryCount() {
        self.retryCount = 0
    }

    private func terminateStreamProcess() {
        if let process = streamProcess {
            process.terminationHandler = nil
            if process.isRunning {
                process.terminate()
            }
        }
        streamPipe?.fileHandleForReading.readabilityHandler = nil
        streamProcess = nil
        streamPipe = nil
        streamGeneration += 1
        streamQueue.async { [weak self] in self?.clearLineBuffer() }
    }

    private func launchStreamProcess() {
        pendingRelaunch?.cancel()
        pendingRelaunch = nil
        guard isStreamingActive else { return }

        guard let binPath = resolveBinaryPath() else {
            print("[now-playing] media-control binary not found. Cannot stream updates.")
            DispatchQueue.main.async { [weak self] in
                self?.onUpdateHandler?(nil)
            }
            // Fork: look again later, so installing it from Homebrew works without a restart
            relaunch(after: HelperRestartPolicy.delay(forAttempt: HelperRestartPolicy.quickRetries + 1))
            return
        }

        terminateStreamProcess()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binPath)
        process.arguments = ["stream", "--no-diff"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let readHandle = pipe.fileHandleForReading
        let generation = streamGeneration
        let queue = streamQueue

        readHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            queue.async { self?.handleStreamData(data, generation: generation) }
        }

        process.terminationHandler = { [weak self] proc in
            guard let self = self else { return }
            readHandle.readabilityHandler = nil

            DispatchQueue.main.async {
                guard self.isStreamingActive else { return }

                // Fork: keep retrying, slowly after the quick retries, instead of giving up until
                // the phone reconnects. Before, the phone showed Nothing Playing for good.
                self.retryCount += 1
                let delay = HelperRestartPolicy.delay(forAttempt: self.retryCount)
                print("[now-playing] media-control stream stopped. Retry \(self.retryCount) in \(delay)s")
                if self.retryCount == HelperRestartPolicy.quickRetries + 1 {
                    self.onUpdateHandler?(nil)
                }
                self.relaunch(after: delay)
            }
        }

        self.streamProcess = process
        self.streamPipe = pipe

        do {
            try process.run()
            print("[now-playing] Successfully launched media-control stream --no-diff")
        } catch {
            print("[now-playing] Failed to launch media-control stream:", error)
            process.terminationHandler = nil
            retryCount += 1
            relaunch(after: HelperRestartPolicy.delay(forAttempt: retryCount))
        }
    }

    /// Runs on `streamQueue` only.
    private func clearLineBuffer() {
        lineBuffer.removeAll()
    }

    /// Runs on `streamQueue` only.
    private func handleStreamData(_ data: Data, generation: Int) {
        // A stopped process's last bytes may still arrive; they belong to no line of the new one.
        guard generation == streamGeneration else { return }
        lineBuffer.append(data)

        while let newlineIndex = lineBuffer.firstIndex(of: UInt8(ascii: "\n")) {
            let lineData = lineBuffer.subdata(in: 0..<newlineIndex)
            lineBuffer.removeSubrange(0...newlineIndex)

            guard !lineData.isEmpty else { continue }
            // The helper is working again, so the next stop starts with quick retries.
            DispatchQueue.main.async { [weak self] in self?.retryCount = 0 }
            parseStreamLine(lineData)
        }
    }

    private func parseStreamLine(_ lineData: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: lineData) else {
            if let lineStr = String(data: lineData, encoding: .utf8) {
                print("[now-playing] Raw line (non-JSON): \(lineStr)")
            }
            return
        }

        let dict: [String: Any]? = {
            if let root = obj as? [String: Any] {
                if let payload = root["payload"] as? [String: Any] {
                    return payload.isEmpty ? nil : payload
                }
                if root.keys.contains("type") && root.keys.contains("payload") {
                    return nil
                }
                return root.isEmpty ? nil : root
            }
            return nil
        }()

        let info: NowPlayingInfo? = {
            guard let payload = dict, !payload.isEmpty else { return nil }
            var item = NowPlayingInfo()
            item.updateFromPayload(payload)
            return item
        }()

        if let info = info {
            print("[now-playing] Parsed update: '\(info.title ?? "")' by '\(info.artist ?? "")' (playing: \(info.isPlaying ?? false))")
        } else {
            print("[now-playing] Parsed update: no media payload")
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isStreamingActive else { return }
            self.onUpdateHandler?(info)
        }
    }




    func play() { runCommand("play") }
    func pause() { runCommand("pause") }
    func toggle() { runCommand("toggle-play-pause") }
    func next() { runCommand("next-track") }
    func previous() { runCommand("previous-track") }
    func stop() { runCommand("stop") }

    private func runCommand(_ cmd: String) {
        guard let binPath = resolveBinaryPath() else {
            print("[now-playing] media-control binary not found. Install with: brew install media-control")
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binPath)
        process.arguments = [cmd]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try? process.run()
    }
}
