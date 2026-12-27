//
//  FocusSyncSettingsRow.swift
//  airsync-mac
//
//  Fork: the Focus sync switch and the two shortcuts it needs.
//

import SwiftUI

struct FocusSyncSettingsRow: View {
    @AppStorage(FocusFollower.enabledKey) private var enabled = false
    @State private var missing: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "moon")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow my phone's Do Not Disturb")
                        .font(.body)
                    Text("Runs your shortcuts \"\(FocusSync.onShortcut)\" and \"\(FocusSync.offShortcut)\" when Do Not Disturb changes on your phone. In each, add a Set Focus action.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Toggle("", isOn: $enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            if enabled && !missing.isEmpty {
                Text("Not found in Shortcuts yet: \(missing.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .padding(.leading, 36)
            }
            Text("The other way: in Shortcuts, use the AirSync action \"Set Phone Do Not Disturb\", for example in an automation that runs when a Focus turns on.")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.leading, 36)
        }
        .onAppear(perform: check)
        .onChange(of: enabled) { _, _ in check() }
    }

    private func check() {
        guard enabled else { return }
        FocusFollower.shared.missingShortcuts { missing = $0 }
    }
}
