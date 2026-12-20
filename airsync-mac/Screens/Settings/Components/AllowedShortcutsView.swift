//
//  AllowedShortcutsView.swift
//  airsync-mac
//

import SwiftUI

/// Tick the Shortcuts your main device may run on this Mac. Nothing is ticked by default.
struct AllowedShortcutsView: View {
    @ObservedObject var service: MacShortcutsService = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Shortcuts your phone can run", systemImage: "square.2.layers.3d")
                Spacer()
                if service.isLoadingInstalled {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Refresh") { service.refreshInstalledShortcuts() }
                }
            }

            Text("Only ticked shortcuts run when your phone asks. Your phone can also lock the Mac and sleep its display.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if service.installedShortcuts.isEmpty && !service.isLoadingInstalled {
                Text("No shortcuts found. Make one in the Shortcuts app, then press Refresh.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(service.installedShortcuts, id: \.self) { name in
                Toggle(name, isOn: Binding(
                    get: { service.isAllowed(name) },
                    set: { service.setAllowed(name, $0) }
                ))
                .toggleStyle(.checkbox)
            }
        }
        .onAppear { service.refreshInstalledShortcuts() }
    }
}
