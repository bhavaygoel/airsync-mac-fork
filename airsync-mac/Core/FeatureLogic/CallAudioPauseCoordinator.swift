//
//  CallAudioPauseCoordinator.swift
//  airsync-mac
//
//  Pauses what the Mac is playing while a phone call is ringing or active, and resumes it after
//  the call. Pure logic: playback control and timing are injected.
//

import Foundation

/// Controls the Mac's current media playback.
protocol MediaPlaybackControlling: AnyObject {
    /// `true` only when the Mac is known to be playing. Unknown counts as not playing, so the
    /// coordinator never starts playback that was not running before the call.
    var isPlaying: Bool { get }
    func pause()
    func resume()
}

final class CallAudioPauseCoordinator {
    typealias Scheduler = (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void

    /// Wait a moment after a call ends before resuming, so audio doesn't start while the phone
    /// is still switching its own audio back, and so a second call (call waiting) can cancel it.
    static let defaultResumeDelay: TimeInterval = 1.5

    private let player: MediaPlaybackControlling
    private let isEnabled: () -> Bool
    private let schedule: Scheduler
    private let resumeDelay: TimeInterval

    private var activeCallIds: Set<String> = []
    private var pausedByCall = false
    /// Bumped whenever a scheduled resume must no longer run.
    private var resumeGeneration = 0

    init(
        player: MediaPlaybackControlling,
        isEnabled: @escaping () -> Bool,
        resumeDelay: TimeInterval = CallAudioPauseCoordinator.defaultResumeDelay,
        schedule: @escaping Scheduler = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.player = player
        self.isEnabled = isEnabled
        self.resumeDelay = resumeDelay
        self.schedule = schedule
    }

    /// A call is ringing, being dialled or in progress.
    func callStarted(id: String) {
        activeCallIds.insert(id)
        resumeGeneration += 1 // a pending resume from a previous call must not fire now
        guard !pausedByCall, isEnabled(), player.isPlaying else { return }
        player.pause()
        pausedByCall = true
    }

    /// The phone reported that its calls ended (ended, rejected, missed or idle). Like the rest
    /// of the app, any such event ends every call.
    func callsEnded() {
        activeCallIds.removeAll()
        guard pausedByCall else { return }
        resumeGeneration += 1
        let generation = resumeGeneration
        schedule(resumeDelay) { [weak self] in
            guard let self, self.resumeGeneration == generation, self.activeCallIds.isEmpty, self.pausedByCall else { return }
            self.pausedByCall = false
            self.player.resume()
        }
    }

    /// The phone disconnected without reporting the end of the call. Playback stays paused:
    /// resuming music while the user may still be on a call is worse than leaving it paused.
    func phoneDisconnected() {
        activeCallIds.removeAll()
        pausedByCall = false
        resumeGeneration += 1
    }

    var isHoldingPlaybackForCall: Bool { pausedByCall }
}
