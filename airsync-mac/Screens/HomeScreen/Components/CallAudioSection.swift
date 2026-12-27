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

    var body: some View {
        if inCall && audio.isAvailable {
            CallAudioControls(
                status: audio.status,
                isMuted: audio.isMuted,
                useMac: audio.useMac,
                usePhone: audio.usePhone,
                toggleMute: audio.toggleMute
            )
        }
    }
}
