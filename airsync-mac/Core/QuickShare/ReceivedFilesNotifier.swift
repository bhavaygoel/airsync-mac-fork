//
//  ReceivedFilesNotifier.swift
//  airsync-mac
//
//  Tells the user where files from a device were saved, with Show in Finder and, for a single
//  document, picture or media file, Open. The wording lives in ReceivedFilesNotice (Core/FeatureLogic).
//

import AppKit
import Foundation
import UniformTypeIdentifiers
import UserNotifications

enum ReceivedFilesNotifier {
    static let notificationType = "receivedFiles"
    static let openAction = "RECEIVED_FILES_OPEN"
    static let showAction = "RECEIVED_FILES_SHOW"
    private static let openableCategory = "RECEIVED_FILES_OPENABLE"
    private static let finderOnlyCategory = "RECEIVED_FILES"
    private static let pathsKey = "paths"

    /// Adds this notification's categories without removing other features' categories.
    static func registerCategories() {
        let open = UNNotificationAction(identifier: openAction, title: "Open", options: [.foreground])
        let show = UNNotificationAction(identifier: showAction, title: "Show in Finder", options: [.foreground])
        let categories: Set<UNNotificationCategory> = [
            UNNotificationCategory(identifier: openableCategory, actions: [open, show], intentIdentifiers: []),
            UNNotificationCategory(identifier: finderOnlyCategory, actions: [show], intentIdentifiers: []),
        ]
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            let others = existing.filter { category in
                !categories.contains(where: { $0.identifier == category.identifier })
            }
            center.setNotificationCategories(others.union(categories))
        }
    }

    /// Call when a transfer from a device has been written to disk.
    static func notify(savedFiles urls: [URL], from deviceName: String?) {
        guard let notice = ReceivedFilesNotice(
            deviceName: deviceName ?? "",
            fileNames: urls.map(\.lastPathComponent),
            singleFileIsSafeToOpen: urls.count == 1 && isSafeToOpen(urls[0])
        ) else { return }

        // Another feature may have replaced the categories since launch, so add ours again.
        registerCategories()

        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        content.categoryIdentifier = notice.offersOpen ? openableCategory : finderOnlyCategory
        content.userInfo = ["type": notificationType, pathsKey: urls.map(\.path)]

        let request = UNNotificationRequest(identifier: "received_files_" + UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { print("[quickshare] Could not show the received files notification: \(error)") }
        }
    }

    /// Handles a click on the notification or one of its buttons. A click on the notification
    /// itself shows the files in Finder; nothing is opened unless the user chose Open.
    static func handle(_ response: UNNotificationResponse) {
        let paths = response.notification.request.content.userInfo[pathsKey] as? [String] ?? []
        let files = receivedFiles(at: paths)
        guard !files.isEmpty else {
            print("[quickshare] The received files are no longer in Downloads")
            return
        }

        // userInfo is only a hint: the file type is checked again before anything is opened.
        if response.actionIdentifier == openAction, files.count == 1, isSafeToOpen(files[0]) {
            NSWorkspace.shared.open(files[0])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(files)
        }
    }

    /// The paths that still name a regular file directly inside the Downloads folder, where
    /// Quick Share saves. Anything else is dropped.
    private static func receivedFiles(at paths: [String]) -> [URL] {
        guard let downloads = try? FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                           appropriateFor: nil, create: false)
            .resolvingSymlinksInPath().standardizedFileURL else { return [] }
        return paths.compactMap { path in
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            guard url.deletingLastPathComponent().path == downloads.path,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
            return url
        }
    }

    /// Documents, pictures and media open in their usual app. Apps, scripts, installers, disk
    /// images, archives, web pages and executable files only ever get Show in Finder.
    static func isSafeToOpen(_ url: URL) -> Bool {
        if (try? url.resourceValues(forKeys: [.isExecutableKey]))?.isExecutable == true { return false }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        let blocked: [UTType] = [.executable, .application, .applicationBundle, .script, .sourceCode,
                                 .package, .archive, .diskImage, .html, .xml]
        if blocked.contains(where: { type.conforms(to: $0) }) { return false }
        let allowed: [UTType] = [.image, .audiovisualContent, .pdf, .plainText, .rtf, .presentation, .spreadsheet]
        return allowed.contains(where: { type.conforms(to: $0) })
    }
}
