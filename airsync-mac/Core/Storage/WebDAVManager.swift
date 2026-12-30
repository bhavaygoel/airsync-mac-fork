//
//  WebDAVManager.swift
//  airsync-mac
//
//  Created by Sameera Sandakelum on 2026-05-21.
//

import Foundation
import Cocoa
import Combine

class WebDAVManager {
    static let shared = WebDAVManager()
    
    private let mountPoint = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/com.airsync.mac/AndroidVolume")
    
    private(set) var isMounted = false

    /// Fork: the main device's way in for this connection, from its handshake. Main thread only.
    var offer: FileAccessOffer?
    /// Fork: the address mounted or being mounted. A phone that reconnects brings a new one, which
    /// replaces the old mount. Main thread only.
    private var mountedURL: String?
    /// Fork: one mount or unmount at a time, in order (they ran side by side before).
    private let queue = DispatchQueue(label: "com.airsync.webdav", qos: .userInitiated)
    
    private init() {}
    
    func mount(ipAddress: String) {
        guard let offer else {
            print("[webdav] Not mounting: this device didn't offer its files")
            return
        }
        let finalUrl = offer.url(host: ipAddress)
        guard mountedURL != finalUrl else { return }
        mountedURL = finalUrl
        
        queue.async {
            // 1. Force unmount and clean directory
            self.unmountSilently()
            
            do {
                if FileManager.default.fileExists(atPath: self.mountPoint.path) {
                    try? FileManager.default.removeItem(at: self.mountPoint)
                }
                try FileManager.default.createDirectory(at: self.mountPoint, withIntermediateDirectories: true)
                
                // 2. Mount the WebDAV server
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/sbin/mount_webdav")
                
                print("[webdav] Attempting to mount \(ipAddress) to \(self.mountPoint.path)")
                
                // Revert to simple command that works
                process.arguments = [finalUrl, self.mountPoint.path]
                
                try process.run()
                process.waitUntilExit()
                
                if process.terminationStatus == 0 {
                    self.isMounted = true
                    print("[webdav] Successfully mounted Android volume")
                    DispatchQueue.main.async {
                        AppState.shared.objectWillChange.send()
                    }
                } else {
                    print("[webdav] Failed to mount WebDAV volume. Status: \(process.terminationStatus)")
                    self.forgetMount(of: finalUrl)
                }
            } catch {
                print("[webdav] Error in mount process: \(error)")
                self.forgetMount(of: finalUrl)
            }
        }
    }

    /// Lets the next attempt try the same address again.
    private func forgetMount(of url: String) {
        DispatchQueue.main.async {
            if self.mountedURL == url { self.mountedURL = nil }
        }
    }
    
    func unmount() {
        mountedURL = nil
        queue.async {
            self.unmountSilently()
            self.isMounted = false
            DispatchQueue.main.async {
                AppState.shared.objectWillChange.send()
            }
        }
    }
    
    private func unmountSilently() {
        // Try diskutil first
        let diskutil = Process()
        diskutil.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        diskutil.arguments = ["unmount", "force", self.mountPoint.path]
        try? diskutil.run()
        diskutil.waitUntilExit()
        
        // Fallback to umount if directory still exists or diskutil failed
        let umount = Process()
        umount.executableURL = URL(fileURLWithPath: "/sbin/umount")
        umount.arguments = ["-f", self.mountPoint.path]
        try? umount.run()
        umount.waitUntilExit()
    }
    
    func openInFinder() {
        if FileManager.default.fileExists(atPath: mountPoint.path) {
            NSWorkspace.shared.open(mountPoint)
        }
    }
}
