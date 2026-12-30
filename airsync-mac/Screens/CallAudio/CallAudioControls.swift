//
//  CallAudioControls.swift
//  airsync-mac
//
//  Fork: where a call's audio is, and the buttons to move and mute it. Only SwiftUI is
//  used here, so CI can render it for pull request screenshots.
//

import SwiftUI

struct CallAudioControls: View {
    enum Status: Equatable {
        case off, connecting, on
        case failed(String)
    }

    let status: Status
    let isMuted: Bool
    var phoneMicOn = false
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
                if phoneMicOn {
                    Text("Your phone's mic is still on")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                HStack(spacing: 12) {
                    Button(action: toggleMute) {
                        Label(isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "mic.slash.fill" : "mic.fill")
                    }
                    Button(action: usePhone) { Label("Use phone", systemImage: "iphone") }
                }
            case .failed(let message):
                Text(message)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: useMac) { Label("Try again", systemImage: "arrow.clockwise") }
            }
        }
        .controlSize(.large)
    }
}
