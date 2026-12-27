import SwiftUI
import AppKit
import Foundation

@MainActor
struct QuickShareTransferSheet: View {
    @ObservedObject var manager = QuickShareManager.shared
    @ObservedObject var appState = AppState.shared
    @ObservedObject var directSender = DirectFileSender.shared
    /// Fork: how long Quick Share may look for the phone before the files go over AirSync.
    private static let airSyncFallbackDelay: UInt64 = 8_000_000_000
    
    var body: some View {
        ZStack {
            VisualEffectBlur(material: NSVisualEffectView.Material.hudWindow, blendingMode: NSVisualEffectView.BlendingMode.behindWindow)
                .edgesIgnoringSafeArea(Edge.Set.all)
            
            VStack(spacing: 20) {

                if directSender.state != .idle {
                    directSendView
                } else if manager.transferState == .discovering {
                    VStack(alignment: .leading, spacing: 10) {
                        if let targetName = manager.autoTargetDeviceName {
                            // Special Auto-Targeting UI for Menubar/Drop
                            VStack(spacing: 20) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(String(format: Localizer.shared.text("quickshare.waiting_for"), targetName))
                                            .font(.subheadline).bold()
                                        Text(Localizer.shared.text("quickshare.searching"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                
                                if directSender.isAvailable {
                                    // Fork: Quick Share can't always see the phone (on its own
                                    // hotspot, say); the AirSync connection can carry the files.
                                    Text("Not found yet? The files can go over the AirSync connection instead.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                HStack(spacing: 12) {
                                    if directSender.isAvailable {
                                        GlassButtonView(label: "Send over AirSync", size: .regular, primary: true) {
                                            sendOverAirSync()
                                        }
                                    }
                                    GlassButtonView(label: Localizer.shared.text("quickshare.more_devices"), size: .regular) {
                                        manager.autoTargetDeviceName = nil
                                    }
                                    
                                    GlassButtonView(label: Localizer.shared.text("quickshare.cancel"), size: .regular) {
                                        manager.stopDiscovery()
                                        appState.showingQuickShareTransfer = false
                                    }
                                }
                            }
                            .task(id: targetName) {
                                // Fork: if Quick Share still hasn't found the phone, send over AirSync.
                                try? await Task.sleep(nanoseconds: Self.airSyncFallbackDelay)
                                guard !Task.isCancelled, manager.transferState == .discovering,
                                      manager.autoTargetDeviceName == targetName, directSender.isAvailable else { return }
                                sendOverAirSync()
                            }
                            // .frame(minHeight: 150)
                        } else {
                            // Default Device Selection UI
                            HStack {
                                Text(Localizer.shared.text("quickshare.select_device"))
                                    .font(.subheadline)
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                            }
                            
                            RadarView(devices: manager.discoveredDevices) { device in
                                manager.sendFiles(urls: manager.transferURLs, to: device)
                            }
                            .frame(height: 250)
                            
                            GlassButtonView(label: Localizer.shared.text("quickshare.cancel"), size: .large) {
                                manager.stopDiscovery()
                                appState.showingQuickShareTransfer = false
                            }
                        }
                    }
                } else {
                    transferStatusView
                }
            }
            .padding(20)
        }

        .frame(minWidth: 350)
        .animation(.default, value: manager.transferState)
    }

    private func sendOverAirSync() {
        let urls = manager.handOffToAirSync()
        if !directSender.send(urls: urls) {
            appState.showingQuickShareTransfer = false
        }
    }

    /// Fork: progress and result of sending over the AirSync connection.
    private var directSendView: some View {
        VStack(spacing: 12) {
            switch directSender.state {
            case .sending(let name, let number, let count, let progress):
                Text(count > 1 ? "Sending over AirSync (\(number) of \(count))" : "Sending over AirSync")
                    .font(.headline)
                Text(name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ProgressView(value: progress)
                GlassButtonView(label: Localizer.shared.text("quickshare.cancel"), size: .regular) {
                    directSender.cancel()
                    appState.showingQuickShareTransfer = false
                }
            case .sent(let count):
                Label(count == 1 ? "Sent to your phone's Downloads" : "Sent \(count) files to your phone's Downloads",
                      systemImage: "checkmark.circle.fill")
                    .font(.headline)
                closeButton
            case .failed(let message):
                Label("Not sent", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                closeButton
            case .idle:
                EmptyView()
            }
        }
    }

    private var closeButton: some View {
        GlassButtonView(label: "Done", size: .regular, primary: true) {
            directSender.dismiss()
            appState.showingQuickShareTransfer = false
        }
    }

    private var transferStatusView: some View {
        VStack(spacing: 15) {
            
            if case .awaitingPin(let pin, _) = manager.transferState {
                VStack(spacing: 5) {
                    Text(Localizer.shared.text("quickshare.confirm_pin"))
                        .font(.subheadline)
                    Text(pin)
                        .font(.system(size: 32, weight: .bold, design: .monospaced))
                        .padding()
                        .background(Color.secondary.opacity(0.1))
                        .cornerRadius(10)
                }
            } else if case .receiving = manager.transferState {
                VStack(spacing: 8) {
                    Text(Localizer.shared.text("quickshare.receiving"))
                        .font(.headline)
                    ProgressView(value: manager.transferProgress)
                    Text("\(Int(manager.transferProgress * 100))%")
                        .font(.caption)
                }
            } else if case .incomingAwaitingConsent(let metadata, let device) = manager.transferState {
                VStack(spacing: 15) {
                    VStack(spacing: 5) {
                        Image(systemName: iconForDeviceType(device.type))
                            .font(.system(size: 40))
                            .padding(.bottom, 5)
                        Text(device.name)
                            .font(.subheadline).bold()
                        
                        let fileStr: String = {
                            if let textTitle = metadata.textDescription {
                                return textTitle
                            } else if metadata.files.count == 1 {
                                return metadata.files[0].name
                            } else {
                                return String(format: Localizer.shared.text("n_files"), metadata.files.count)
                            }
                        }()
                        
                        Text(fileStr)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    
                    if let pin = metadata.pinCode {
                        Text(pin)
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .background(Color.secondary.opacity(0.1))
                            .cornerRadius(8)
                    }
                    
                    HStack(spacing: 15) {
                        GlassButtonView(label: Localizer.shared.text("quickshare.decline"), size: .large) {
                            manager.handleUserConsent(transferID: metadata.id, accepted: false)
                        }
                        .foregroundStyle(.red)
                        
                        GlassButtonView(label: Localizer.shared.text("quickshare.accept"), size: .large, primary: true) {
                            manager.handleUserConsent(transferID: metadata.id, accepted: true)
                        }
                        .foregroundStyle(.green)
                    }
                }
            } else if case .sending = manager.transferState {
                VStack(spacing: 8) {
                    Text(Localizer.shared.text("quickshare.sending"))
                        .font(.headline)
                    ProgressView(value: manager.transferProgress)
                    Text("\(Int(manager.transferProgress * 100))%")
                        .font(.caption)
                }
            } else if case .connecting = manager.transferState {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(Localizer.shared.text("quickshare.connecting"))
                        .font(.caption)
                }
            } else if manager.transferState == .finished {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(.green)
                    Text(Localizer.shared.text("quickshare.finished"))
                        .font(.headline)
                }
            } else if case .failed(let error) = manager.transferState {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(.red)
                    Text(Localizer.shared.text("quickshare.failed"))
                        .font(.headline)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            
            if manager.transferState == .finished {
                GlassButtonView(label: Localizer.shared.text("quickshare.done"), size: .large, primary: true) {
                    manager.stopDiscovery()
                    appState.showingQuickShareTransfer = false
                }
            } else if manager.transferState != .idle && manager.transferState != .finished {
                GlassButtonView(label: Localizer.shared.text("quickshare.cancel"), size: .large) {
                    manager.stopDiscovery()
                    appState.showingQuickShareTransfer = false
                }
            }
        }
    }

    private func iconForDeviceType(_ type: RemoteDeviceInfo.DeviceType) -> String {
        switch type {
        case .phone: return "iphone"
        case .tablet: return "ipad"
        case .computer: return "macbook"
        default: return "questionmark.circle"
        }
    }
}
