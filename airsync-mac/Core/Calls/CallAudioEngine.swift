//
//  CallAudioEngine.swift
//  airsync-mac
//
//  Fork: the Mac's microphone and speakers for a call, through the system's default devices.
//  Voice processing is on, which cancels the echo of the speakers from the microphone.
//

import AVFoundation
import Foundation

nonisolated final class CallAudioEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()

    // Guarded by `lock`.
    private var playout = CallAudioPlayout()
    private var muted = false
    private var fromPhone = CallAudioMeter()
    private var toSpeaker = CallAudioMeter()
    private var fromMic = CallAudioMeter()
    private var restarts = 0
    // Used on the input tap's thread only.
    private var framer = CallAudioFramer()

    private var source: AVAudioSourceNode?
    private var onFrame: (@Sendable (Data) -> Void)?
    private var deviceChanges: NSObjectProtocol?

    func setMuted(_ value: Bool) {
        lock.withLock { muted = value }
    }

    /// The caller's voice, 16 kHz mono 16-bit.
    func play(_ frame: Data) {
        lock.withLock {
            fromPhone.add(frame)
            playout.write(frame)
        }
    }

    /// One log line about the audio since the last one.
    func report() -> String {
        let output = engine.outputNode.outputFormat(forBus: 0)
        let running = engine.isRunning
        return lock.withLock {
            "from phone: \(fromPhone.take()); to speaker: \(toSpeaker.take()); from mic: \(fromMic.take()); " +
                "engine running: \(running), output \(Int(output.sampleRate)) Hz \(output.channelCount) ch, " +
                "restarts: \(restarts)"
        }
    }

    /// Opens the microphone; `onFrame` gets it in whole 20 ms frames. `onFailure` is called when
    /// the audio stops for good later on (a headset change it couldn't recover from).
    func start(onFrame: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable () -> Void) throws {
        self.onFrame = onFrame
        try engine.inputNode.setVoiceProcessingEnabled(true)
        try connect()
        // Headphones plugged in or out: the formats change and the engine stops.
        deviceChanges = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // Turning voice processing on can post this while the engine is still running;
            // restarting then would cut the audio for nothing.
            guard let self, !self.engine.isRunning else { return }
            self.disconnect()
            self.lock.withLock { self.restarts += 1 }
            do {
                try self.connect()
            } catch {
                print("[call-audio] The Mac's audio didn't restart: \(error)")
                onFailure()
            }
        }
    }

    func stop() {
        // Never started: asking for the input node now would open the microphone
        guard onFrame != nil else { return }
        onFrame = nil
        if let deviceChanges { NotificationCenter.default.removeObserver(deviceChanges) }
        deviceChanges = nil
        disconnect()
    }

    private func connect() throws {
        let input = engine.inputNode
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hardware.sampleRate,
                                       channels: 1, interleaved: false),
              let wire = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(CallAudio.sampleRate),
                                       channels: 1, interleaved: true),
              let playback = AVAudioFormat(standardFormatWithSampleRate: Double(CallAudio.sampleRate), channels: 1),
              let converter = AVAudioConverter(from: mono, to: wire)
        else { throw NSError(domain: "CallAudio", code: 1) }

        let node = AVAudioSourceNode(format: playback) { [weak self] _, _, frameCount, buffers in
            let count = Int(frameCount)
            let samples = self?.nextSamples(count) ?? [Int16](repeating: 0, count: count)
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                guard let out = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for index in 0..<count { out[index] = Float(samples[index]) / 32768 }
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: playback)
        source = node

        input.installTap(onBus: 0, bufferSize: 1024, format: hardware) { [weak self] buffer, _ in
            self?.capture(buffer, mono: mono, wire: wire, converter: converter)
        }
        engine.prepare()
        try engine.start()
    }

    private func disconnect() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if let source { engine.detach(source) }
        source = nil
    }

    private func nextSamples(_ count: Int) -> [Int16] {
        lock.withLock {
            let samples = playout.read(count)
            toSpeaker.add(samples)
            return samples
        }
    }

    /// Voice processing can report several input channels; the first carries the voice.
    private func capture(_ buffer: AVAudioPCMBuffer, mono: AVAudioFormat, wire: AVAudioFormat,
                         converter: AVAudioConverter) {
        guard let channel = buffer.floatChannelData?[0],
              let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let firstChannel = first.floatChannelData?[0] else { return }
        first.frameLength = buffer.frameLength
        firstChannel.update(from: channel, count: Int(buffer.frameLength))

        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * wire.sampleRate / mono.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: wire, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return first
        }
        guard error == nil, output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return }

        let isMuted = lock.withLock {
            fromMic.add(Array(UnsafeBufferPointer(start: samples, count: Int(output.frameLength))))
            return muted
        }
        let bytes = Int(output.frameLength) * 2
        let data = isMuted ? Data(count: bytes) : Data(bytes: samples, count: bytes)
        if let onFrame { framer.append(data).forEach(onFrame) }
    }
}
