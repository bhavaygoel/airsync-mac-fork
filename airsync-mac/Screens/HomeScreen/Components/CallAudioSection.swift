//
//  CallAudioSection.swift
//  airsync-mac
//
//  Fork: the call audio buttons, shown while the main phone is in a call and can carry it.
//

import SwiftUI

struct CallAudioSection: View {
    @ObservedObject private var audio = CallAudioService.shared
    @ObservedObject private var server = WebSocketServer.shared
    let callEvent: CallEvent

    private var inCall: Bool { callEvent.state == .offhook || callEvent.state == .accepted }

    private var shown: CallAudioControls.Status {
        switch audio.status {
        case .off: .off
        case .connecting: .connecting
        case .on: .on
        case .failed(let failure): .failed(failure.message)
        }
    }

    var body: some View {
        if inCall && audio.isAvailable {
            CallAudioControls(
                status: shown,
                isMuted: audio.isMuted,
                phoneMicOn: audio.phoneMicOn,
                useMac: audio.useMac,
                usePhone: audio.usePhone,
                toggleMute: audio.toggleMute
            )
        }
    }
}
