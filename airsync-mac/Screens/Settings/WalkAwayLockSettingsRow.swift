//
//  WalkAwayLockSettingsRow.swift
//  airsync-mac
//
//  Fork: the walk-away lock switch and how far away it should lock.
//

import SwiftUI

struct WalkAwayLockSettingsRow: View {
    @AppStorage(WalkAwayLock.enabledKey) private var enabled = false
    @AppStorage(WalkAwayLock.distanceKey) private var distance = WalkAwayDetector.Distance.room.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "lock.badge.clock")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Lock when my phone walks away")
                        .font(.body)
                    Text("Locks this Mac when your phone stays out of Bluetooth range for about 20 seconds. It never unlocks the Mac. Needs the phone connected over Bluetooth.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Toggle("", isOn: $enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if enabled {
                Picker("Lock when the phone is", selection: $distance) {
                    Text("A few steps away").tag(WalkAwayDetector.Distance.near.rawValue)
                    Text("Out of the room").tag(WalkAwayDetector.Distance.room.rawValue)
                    Text("Well away").tag(WalkAwayDetector.Distance.far.rawValue)
                }
                .pickerStyle(.segmented)
                .padding(.leading, 36)
            }
        }
        .onChange(of: enabled) { _, _ in WalkAwayLock.shared.refresh() }
        .onChange(of: distance) { _, _ in WalkAwayLock.shared.refresh() }
    }
}
