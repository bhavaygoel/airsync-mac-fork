//
//  CallAudioPauseService.swift
//  airsync-mac
//
//  Connects CallAudioPauseCoordinator (Core/FeatureLogic) to the phone's call events and to the
//  Mac's media playback.
//

import Foundation

enum CallFeatureSettings {
    static let pauseMediaDuringCallsKey = "pauseMacMediaDuringCalls"

    /// On unless the user turned it off.
    static var isPauseMediaDuringCallsEnabled: Bool {
        UserDefaults.standard.object(forKey: pauseMediaDuringCallsKey) as? Bool ?? true
    }
}

/// Reads and controls the Mac's now-playing session through the `media-control` helper the app
/// already uses for media keys. Without that helper `isPlaying` stays false, so nothing pauses.
final class NowPlayingPlaybackController: MediaPlaybackControlling {
    var isPlaying: Bool { MacInfoSyncManager.shared.isPlaying }
    func pause() { NowPlayingCLI.shared.pause() }
    func resume() { NowPlayingCLI.shared.play() }
}

final class CallAudioPauseService {
    static let shared = CallAudioPauseService()

    private let coordinator: CallAudioPauseCoordinator

    init(coordinator: CallAudioPauseCoordinator = CallAudioPauseCoordinator(
        player: NowPlayingPlaybackController(),
        isEnabled: { CallFeatureSettings.isPauseMediaDuringCallsEnabled }
    )) {
        self.coordinator = coordinator
    }

    /// Call on the main thread for every call event from the phone.
    func handle(_ event: CallEvent) {
        switch event.state {
        case .ringing, .offhook, .accepted:
            coordinator.callStarted(id: event.eventId)
        case .ended, .rejected, .missed, .idle:
            coordinator.callsEnded()
        }
    }

    func phoneDisconnected() {
        coordinator.phoneDisconnected()
    }
}
