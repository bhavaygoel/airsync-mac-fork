//
//  PhoneHotspotSettingsRow.swift
//  airsync-mac
//
//  Fork: the phone hotspot's Wi-Fi name and whether the Mac joins it as soon as it turns on.
//

import SwiftUI

struct PhoneHotspotSettingsRow: View {
    @AppStorage(PhoneHotspotMonitor.nameKey) private var name = ""
    @AppStorage(PhoneHotspotMonitor.autoJoinKey) private var autoJoin = true

    private var nameIsValid: Bool { name.isEmpty || PhoneHotspot.isValidSSID(name.trimmingCharacters(in: .whitespaces)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "personalhotspot")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Join my phone's hotspot right away")
                        .font(.body)
                    Text("When your phone says its hotspot is on, the Mac joins it at once instead of waiting for macOS. It joins only when you turned the hotspot on from this Mac, or when the Mac has no Wi-Fi.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Toggle("", isOn: $autoJoin)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            HStack(spacing: 8) {
                Text("Hotspot name")
                    .font(.caption)
                TextField("As shown in the Wi-Fi menu", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
            }
            .padding(.leading, 36)
            if !nameIsValid {
                Text("A Wi-Fi name is up to 32 characters with no line breaks.")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .padding(.leading, 36)
            }
            Text("Join the hotspot once from the Wi-Fi menu so macOS saves its password. AirSync never stores it.")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.leading, 36)
        }
    }
}
