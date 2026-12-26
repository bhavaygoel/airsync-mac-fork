//
//  FindMyMacAlarm.swift
//  airsync-mac
//
//  Rings the Mac loudly when a phone or tablet asks "find my Mac", then puts the volume back.
//  Pure logic: sound, volume and timing are injected.
//

import Foundation

protocol AlarmSoundPlaying: AnyObject {
    func startLooping()
    func stop()
}

protocol SystemVolumeControlling: AnyObject {
    /// 0 to 100.
    var volume: Int { get }
    var isMuted: Bool { get }
    func setVolume(_ percent: Int)
    func setMuted(_ muted: Bool)
}

final class FindMyMacAlarm {
    typealias Scheduler = (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void

    /// Loud enough to hear across a room without being painful on headphones.
    static let ringVolume = 75
    /// Stops by itself if nobody stops it.
    static let maxRingDuration: TimeInterval = 60

    private let sound: AlarmSoundPlaying
    private let volumeControl: SystemVolumeControlling
    private let schedule: Scheduler
    private let maxDuration: TimeInterval

    private struct SavedAudio {
        let volume: Int
        let wasMuted: Bool
    }
    private var saved: SavedAudio?
    private var generation = 0

    init(
        sound: AlarmSoundPlaying,
        volumeControl: SystemVolumeControlling,
        maxDuration: TimeInterval = FindMyMacAlarm.maxRingDuration,
        schedule: @escaping Scheduler = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.sound = sound
        self.volumeControl = volumeControl
        self.maxDuration = maxDuration
        self.schedule = schedule
    }

    var isRinging: Bool { saved != nil }

    /// Called once each time a ring ends, however it ended (Stop, the device, or the time limit),
    /// so the window can close and the device can be told.
    var onStopped: (() -> Void)?

    func start() {
        generation += 1
        let current = generation
        if saved == nil {
            saved = SavedAudio(volume: volumeControl.volume, wasMuted: volumeControl.isMuted)
            if volumeControl.isMuted { volumeControl.setMuted(false) }
            if volumeControl.volume < Self.ringVolume { volumeControl.setVolume(Self.ringVolume) }
            sound.startLooping()
        }
        // A repeated start extends the ring instead of stacking a second sound.
        schedule(maxDuration) { [weak self] in
            guard let self, self.generation == current else { return }
            self.stop()
        }
    }

    /// Stops ringing and restores the volume and mute state from before the ring.
    func stop() {
        guard let saved else { return }
        generation += 1
        sound.stop()
        volumeControl.setVolume(saved.volume)
        if saved.wasMuted { volumeControl.setMuted(true) }
        self.saved = nil
        onStopped?()
    }
}
