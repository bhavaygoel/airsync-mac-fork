//
//  BrowserTabQuery.swift
//  airsync-mac
//
//  Which browser to ask for its current tab, the AppleScript to ask with, and how to check the
//  answer. Pure logic; running the script is the app's job.
//

import Foundation

struct SupportedBrowser: Equatable {
    let bundleIdentifier: String
    let displayName: String
    /// AppleScript that returns the URL of the front window's current tab. Built only from the
    /// constant bundle identifier, never from outside input.
    let script: String
}

enum BrowserTabQuery {
    /// Checked in this order when the frontmost app is not a browser.
    static let browsers: [SupportedBrowser] = [
        safari("com.apple.Safari", "Safari"),
        safari("com.apple.SafariTechnologyPreview", "Safari Technology Preview"),
        chromium("com.google.Chrome", "Google Chrome"),
        chromium("company.thebrowser.Browser", "Arc"),
        chromium("com.brave.Browser", "Brave"),
        chromium("com.microsoft.edgemac", "Microsoft Edge"),
        chromium("com.vivaldi.Vivaldi", "Vivaldi"),
    ]

    /// The frontmost app if it is a supported browser, otherwise the first supported browser
    /// that is running (clicking the menu bar can make AirSync itself frontmost).
    static func pickBrowser(frontmostBundleIdentifier: String?, runningBundleIdentifiers: [String]) -> SupportedBrowser? {
        if let frontmost = frontmostBundleIdentifier,
           let browser = browsers.first(where: { $0.bundleIdentifier == frontmost }) {
            return browser
        }
        let running = Set(runningBundleIdentifiers)
        return browsers.first { running.contains($0.bundleIdentifier) }
    }

    static let maxURLLength = 8_192

    /// Accepts only a single http or https URL with a host.
    static func validatedURL(from scriptOutput: String?) -> URL? {
        guard let raw = scriptOutput?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw.count <= maxURLLength,
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private static func safari(_ id: String, _ name: String) -> SupportedBrowser {
        SupportedBrowser(bundleIdentifier: id, displayName: name,
                         script: "tell application id \"\(id)\" to return URL of front document")
    }

    private static func chromium(_ id: String, _ name: String) -> SupportedBrowser {
        SupportedBrowser(bundleIdentifier: id, displayName: name,
                         script: "tell application id \"\(id)\" to return URL of active tab of front window")
    }
}
