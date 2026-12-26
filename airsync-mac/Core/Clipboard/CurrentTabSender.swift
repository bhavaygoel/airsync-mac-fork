//
//  CurrentTabSender.swift
//  airsync-mac
//
//  "Send current tab": reads the current tab's URL from the browser and sends it to the
//  connected devices, or to one of them. On Android a link-only clip shows the existing
//  "Continue browsing" notification.
//

import AppKit

/// Where a clip from the Mac goes.
enum ClipboardDestination: Equatable {
    case allDevices
    case device(SessionID, name: String)
}

enum MacClipboardSender {
    /// Sends text from the Mac to every device, or to one chosen device.
    @discardableResult
    static func send(_ text: String, to destination: ClipboardDestination) -> Bool {
        switch destination {
        case .allDevices:
            AppState.shared.sendClipboardToAndroid(text: text)
            return true
        case .device(let session, _):
            guard let payload = ClipboardPayload(text: text, sensitive: false) else { return false }
            return WebSocketServer.shared.peerHub.sendMacClipboard(payload, toDevice: session)
        }
    }

    /// Sends the Mac's current clipboard text to one device. Concealed clips (passwords from a
    /// password manager) keep their sensitive flag.
    static func sendCurrentClipboard(to session: SessionID, name: String) {
        let pasteboard = NSPasteboard.general
        guard let text = pasteboard.string(forType: .string),
              let payload = ClipboardPayload(
                text: text,
                sensitive: pasteboard.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) ?? false
              ) else {
            notify("There is no text on the Mac clipboard to send.")
            return
        }
        let sent = WebSocketServer.shared.peerHub.sendMacClipboard(payload, toDevice: session)
        notify(sent ? "Sent the clipboard to \(name)." : "\(name) is no longer connected.")
    }

    static func notify(_ body: String) {
        AppState.shared.postNativeNotification(id: "send-to-device", appName: "AirSync", title: "Clipboard", body: body)
    }
}

enum CurrentTabSender {
    enum ReadResult: Equatable {
        case url(URL, browser: String)
        case noBrowserRunning
        case noTab(browser: String)
    }

    /// Runs on the main thread: NSAppleScript is main-thread only. The first time for each
    /// browser, macOS asks the user to allow AirSync Fork to control it.
    static func readCurrentTab() -> ReadResult {
        let workspace = NSWorkspace.shared
        guard let browser = BrowserTabQuery.pickBrowser(
            frontmostBundleIdentifier: workspace.frontmostApplication?.bundleIdentifier,
            runningBundleIdentifiers: workspace.runningApplications.compactMap(\.bundleIdentifier)
        ) else {
            return .noBrowserRunning
        }

        var error: NSDictionary?
        let output = NSAppleScript(source: browser.script)?.executeAndReturnError(&error).stringValue
        if let error {
            print("[current-tab] \(browser.displayName) did not answer: \(error[NSAppleScript.errorNumber] ?? "unknown")")
        }
        guard let url = BrowserTabQuery.validatedURL(from: output) else {
            return .noTab(browser: browser.displayName)
        }
        return .url(url, browser: browser.displayName)
    }

    static func sendCurrentTab(to destination: ClipboardDestination = .allDevices) {
        let body: String
        switch readCurrentTab() {
        case .url(let url, let browser):
            let sent = MacClipboardSender.send(url.absoluteString, to: destination)
            switch (destination, sent) {
            case (.allDevices, _): body = "Sent the current \(browser) tab to your devices."
            case (.device(_, let name), true): body = "Sent the current \(browser) tab to \(name)."
            case (.device(_, let name), false): body = "\(name) is no longer connected."
            }
        case .noBrowserRunning:
            body = "Open a tab in Safari, Chrome, Arc, Brave, Edge or Vivaldi first."
        case .noTab(let browser):
            body = "Couldn't read a web page from \(browser). Allow AirSync Fork to control it in System Settings › Privacy & Security › Automation."
        }
        AppState.shared.postNativeNotification(id: "current-tab", appName: "AirSync", title: "Send current tab", body: body)
    }
}
