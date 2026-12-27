//
//  DialSegmentView.swift
//  airsync-mac
//
//  Fork: call a number from the menu bar while the main phone can carry the audio.
//

import SwiftUI

struct DialSegmentView: View {
    @ObservedObject private var appState = AppState.shared
    @ObservedObject private var audio = CallAudioService.shared
    @ObservedObject private var server = WebSocketServer.shared
    @State private var number = ""

    var body: some View {
        if appState.activeCall == nil && audio.isAvailable {
            CallDialField(number: $number, error: audio.dialError) { audio.dial(number) }
                .padding(12)
                .segmentStyle()
        }
    }
}
