//
//  CurrentTabSender.swift
//  airsync-mac
//
//  "Send current tab": reads the current tab's URL from the browser and sends it to the
//  connected devices. On Android a link-only clip shows the "Continue browsing" notification.
//

import AppKit

enum CurrentTabSender {
    enum Outcome: Equatable {
        case sent(browser: String)
        case noBrowserRunning
        case noTab(browser: String)
    }

    /// Runs on the main thread: NSAppleScript is main-thread only. The first time for each
    /// browser, macOS asks the user to allow AirSync Fork to control it.
    static func sendCurrentTab() {
        let workspace = NSWorkspace.shared
        guard let browser = BrowserTabQuery.pickBrowser(
            frontmostBundleIdentifier: workspace.frontmostApplication?.bundleIdentifier,
            runningBundleIdentifiers: workspace.runningApplications.compactMap(\.bundleIdentifier)
        ) else {
            report(.noBrowserRunning)
            return
        }

        var error: NSDictionary?
        let output = NSAppleScript(source: browser.script)?.executeAndReturnError(&error).stringValue
        if let error {
            print("[current-tab] \(browser.displayName) did not answer: \(error[NSAppleScript.errorNumber] ?? "unknown")")
        }
        guard let url = BrowserTabQuery.validatedURL(from: output) else {
            report(.noTab(browser: browser.displayName))
            return
        }
        AppState.shared.sendClipboardToAndroid(text: url.absoluteString)
        report(.sent(browser: browser.displayName))
    }

    private static func report(_ outcome: Outcome) {
        let body: String
        switch outcome {
        case .sent(let browser): body = "Sent the current \(browser) tab to your devices."
        case .noBrowserRunning: body = "Open a tab in Safari, Chrome, Arc, Brave, Edge or Vivaldi first."
        case .noTab(let browser): body = "Couldn't read a web page from \(browser). Allow AirSync Fork to control it in System Settings › Privacy & Security › Automation."
        }
        AppState.shared.postNativeNotification(id: "current-tab", appName: "AirSync", title: "Send current tab", body: body)
    }
}
