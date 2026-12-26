//
//  MediaHelperHint.swift
//  airsync-mac
//
//  Fork: says when the media-control helper is missing, next to the settings that need it, with
//  the one Terminal command that installs it. Shows nothing once it's installed.
//

import AppKit
import SwiftUI

struct MediaHelperHint: View {
    static let installCommand = "brew install media-control"

    @State private var isInstalled = true
    @State private var copied = false

    var body: some View {
        Group {
            if !isInstalled {
                VStack(alignment: .leading, spacing: 8) {
                    Label("The music helper isn't installed", systemImage: "exclamationmark.triangle")
                        .font(.callout.weight(.medium))
                    Text("Showing Mac music on your phone, media keys and pausing for calls need the free media-control helper. Install it with Homebrew in Terminal, then press Check Again.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text(Self.installCommand)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.installCommand, forType: .string)
                            copied = true
                        }
                        Button("Check Again") {
                            refresh()
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        isInstalled = NowPlayingCLI.shared.isHelperInstalled
        if isInstalled { NowPlayingCLI.shared.recheckHelper() }
    }
}

#Preview {
    MediaHelperHint()
        .padding()
        .frame(width: 420)
}
