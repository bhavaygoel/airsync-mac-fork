//
//  AddDeviceWindow.swift
//  airsync-mac
//
//  Fork: shows the pairing QR code again while a device is connected, so a second device (a
//  tablet, say) can join without disconnecting the first. The code stays behind the same
//  Touch ID / password check as on the start screen, because it holds the encryption key.
//

import AppKit
import SwiftUI

final class AddDeviceWindow {
    static let shared = AddDeviceWindow()

    private var window: NSWindow?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 520),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Connect Another Device"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AddDeviceView())
        window.center()
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.window = nil
        }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct AddDeviceView: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("Scan this code with the AirSync app on the other device. Devices already connected stay connected.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, 12)
            QRScannerSidebarView()
        }
        .frame(width: 340, height: 520)
    }
}

#Preview {
    AddDeviceView()
}
