//
//  CallAudioControls.swift
//  airsync-mac
//
//  Fork: where a call's audio is, and the buttons to move and mute it. Only SwiftUI and
//  FeatureLogic are used here, so CI can render it for pull request screenshots.
//

import SwiftUI
#if canImport(FeatureLogic)
import FeatureLogic
#endif

struct CallAudioControls: View {
    let status: CallAudioStatus
    let isMuted: Bool
    var useMac: () -> Void = {}
    var usePhone: () -> Void = {}
    var toggleMute: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            switch status {
            case .off:
                Button(action: useMac) { Label("Talk on this Mac", systemImage: "headphones") }
            case .connecting:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting audio…")
                }
                Button(action: usePhone) { Label("Use phone", systemImage: "iphone") }
            case .on:
                Text(isMuted ? "You're muted" : "Audio on this Mac")
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button(action: toggleMute) {
                        Label(isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "mic.slash.fill" : "mic.fill")
                    }
                    Button(action: usePhone) { Label("Use phone", systemImage: "iphone") }
                }
            case .failed(let failure):
                Text(failure.message)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: useMac) { Label("Try again", systemImage: "arrow.clockwise") }
            }
        }
        .controlSize(.large)
    }
}
