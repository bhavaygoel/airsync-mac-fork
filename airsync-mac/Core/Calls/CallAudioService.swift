//
//  CallAudioService.swift
//  airsync-mac
//
//  Fork: decides when the Mac carries a call's audio and runs the stream. The request goes to
//  the main phone over its Wi-Fi session only, never over Bluetooth or to another device.
//

import AVFoundation
import Combine
import CryptoKit
import Foundation

@MainActor
final class CallAudioService: ObservableObject {
    static let shared = CallAudioService()

    @Published private(set) var status: CallAudioStatus = .off
    @Published private(set) var isMuted = false
    /// Why the last dial didn't work.
    @Published private(set) var dialError: String?
    /// The phone couldn't mute its own microphone, so the caller hears that one too.
    @Published private(set) var phoneMicOn = false

    private var policy = CallAudioPolicy()
    private var link: CallAudioLink?
    private var engine: CallAudioEngine?
    /// Which stream callbacks belong to, so a finished stream can't touch the next one.
    private var stream = 0

    private static let reportInterval: Duration = .seconds(3)
    private static let answerTimeout: Duration = .seconds(25)
    private static let dialTimeout: Duration = .seconds(20)
    private var dialAttempt = 0

    /// The main phone, if it can carry call audio.
    private var phone: ConnectedDevice? {
        WebSocketServer.shared.connectedDevices.first {
            $0.role == .primary && $0.descriptor.capabilities.contains(.callAudio)
        }
    }

    var isAvailable: Bool { phone != nil }

    /// The user answered on this Mac, so the audio should follow.
    func answeredOnMac() {
        guard isAvailable else { return }
        perform(policy.userWantsMac())
    }

    /// Asks the phone to call `text`; the audio comes to this Mac once the call starts.
    func dial(_ text: String) {
        dialError = nil
        guard let number = CallAudio.dialNumber(text) else {
            dialError = "Enter a phone number: digits, with + for a country code"
            return
        }
        guard send(CallAudio.dialType, ["number": number]) else {
            dialError = CallAudio.Failure.noConnection.message
            return
        }
        dialAttempt += 1
        let attempt = dialAttempt
        perform(policy.userWantsMac())
        Task {
            try? await Task.sleep(for: Self.dialTimeout)
            if attempt == dialAttempt { policy.userStoppedWaiting() }
        }
    }

    func dialResult(ok: Bool, failure: CallAudio.Failure?) {
        guard !ok else { return }
        policy.userStoppedWaiting()
        dialError = failure == .noShizuku ? CallAudio.Failure.noShizuku.message : "The phone couldn't place the call"
    }

    func useMac() {
        perform(policy.userWantsMac())
    }

    func usePhone() {
        perform(policy.userWantsPhone())
        status = .off
    }

    func toggleMute() {
        isMuted.toggle()
        engine?.setMuted(isMuted)
    }

    func callChanged(_ event: CallEvent) {
        switch event.state {
        case .ringing:
            perform(policy.callChanged(to: .ringing))
        case .offhook, .accepted:
            perform(policy.callChanged(to: .talking))
        case .ended, .rejected, .missed, .idle:
            perform(policy.callChanged(to: .over))
            status = .off
        }
    }

    func phoneReported(on: Bool, failure: CallAudio.Failure?, micOn: Bool) {
        guard policy.running else { return }
        if on {
            phoneMicOn = micOn
            log("phone mic \(micOn ? "still on" : "muted")")
            return
        }
        // "ended" is how a finished call looks, so it isn't shown as a problem
        fail(failure == .ended ? nil : failure)
    }

    func connectionLost() {
        perform(policy.callChanged(to: .over))
        status = .off
    }

    private func perform(_ action: CallAudioPolicy.Action) {
        switch action {
        case .start: begin()
        case .stop: close()
        case .nothing: break
        }
    }

    private func begin() {
        stream += 1
        let current = stream
        status = .connecting
        isMuted = false
        phoneMicOn = false
        log("asking the phone")
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard current == stream else { return }
            guard allowed else { return fail(.microphoneDenied) }
            open(current)
            try? await Task.sleep(for: Self.answerTimeout)
            if current == stream, status == .connecting { fail(.noAnswer) }
        }
    }

    private func open(_ current: Int) {
        let key = SymmetricKey(size: .bits256)
        // The microphone isn't opened until the phone has connected
        let engine = CallAudioEngine()
        self.engine = engine
        let link = CallAudioLink(key: key, events: CallAudioLink.Events(
            listening: { [weak self] port in
                Task { @MainActor in self?.ask(port: port, key: key, stream: current) }
            },
            connected: { [weak self] in
                Task { @MainActor in self?.startAudio(stream: current) }
            },
            // Straight to the player, so frames keep their order
            audio: { frame in engine.play(frame) },
            closed: { [weak self] in
                Task { @MainActor in
                    guard let self, current == self.stream else { return }
                    self.fail(self.status == .on ? nil : .noConnection)
                }
            }
        ))
        self.link = link
        link.start()
    }

    private func ask(port: UInt16, key: SymmetricKey, stream current: Int) {
        guard current == stream else { return }
        let encoded = key.withUnsafeBytes { Data($0).base64EncodedString() }
        if !send(CallAudio.startType, ["port": Int(port), "key": encoded]) { fail(.noConnection) }
    }

    /// The phone has proved itself; only now is the microphone opened.
    private func startAudio(stream current: Int) {
        guard current == stream, let link, let engine else { return }
        do {
            try engine.start(
                onFrame: { frame in link.send(frame) },
                // Hands the call back to the phone instead of leaving a silent call "on" here
                onFailure: { [weak self] in
                    Task { @MainActor in
                        guard let self, current == self.stream else { return }
                        self.fail(.noAudio)
                    }
                }
            )
        } catch {
            log("The Mac's audio didn't start: \(error)")
            return fail(.noAudio)
        }
        engine.setMuted(isMuted)
        status = .on
        log("on")
        logLevels(of: engine, stream: current)
    }

    /// Levels and counts only, so a call with no sound shows where it stopped.
    private func logLevels(of engine: CallAudioEngine, stream current: Int) {
        Task {
            while current == stream {
                try? await Task.sleep(for: Self.reportInterval)
                if current == stream { log(engine.report()) }
            }
        }
    }

    private func log(_ message: String) {
        print("[call-audio] \(message)")
        // The output is often redirected to a file, which would otherwise hold these back
        fflush(stdout)
    }

    private func fail(_ failure: CallAudio.Failure?) {
        log("stopped: \(failure?.rawValue ?? "ended")")
        policy.streamEnded()
        close()
        status = failure.map(CallAudioStatus.failed) ?? .off
    }

    private func close() {
        guard link != nil || engine != nil || status == .connecting else { return }
        stream += 1
        engine?.stop()
        engine = nil
        link?.stop()
        link = nil
        _ = send(CallAudio.stopType, [:])
        status = .off
    }

    private func send(_ type: String, _ data: [String: Any]) -> Bool {
        guard let phone,
              let json = try? JSONSerialization.data(withJSONObject: ["type": type, "data": data]) else { return false }
        return WebSocketServer.shared.sendData(json, toSession: phone.session)
    }
}
