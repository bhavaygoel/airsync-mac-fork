//
//  WebSocketServer+Outgoing.swift
//  airsync-mac
//

import Foundation
import Swifter
import CryptoKit
import AppKit

extension WebSocketServer {
    
    // MARK: - Sending Helpers

    func broadcast(message: String) {
        lock.lock()
        defer { lock.unlock() }
        guard primarySessionID != nil else { return }
        // Fork: sealed like every other message (upstream wrote the raw text).
        activeSessions.forEach { writeSealed(Data(message.utf8), to: $0) }
    }

    @discardableResult
    func sendToFirstAvailable(message: String) -> Bool {
        return sendDataToFirstAvailable(Data(message.utf8))
    }

    @discardableResult
    func sendDataToFirstAvailable(_ data: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let pId = primarySessionID,
              let session = activeSessions.first(where: { ObjectIdentifier($0) == pId }) else {
            // Fork: no Wi-Fi session, so try the encrypted Bluetooth link with the same message
            return sendOverBluetooth(data)
        }
        writeSealed(data, to: session)
        return true
    }

    /// Sends `data` to one session, encrypted like every other message. Returns `false` when the
    /// session is no longer open.
    @discardableResult
    func sendData(_ data: Data, toSession id: SessionID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let session = activeSessions.first(where: { ObjectIdentifier($0) == id.objectIdentifier }) else {
            return false
        }
        writeSealed(data, to: session)
        return true
    }

    /// Closes one session with a WebSocket close frame. The device sees a normal close.
    func closeSession(_ id: SessionID) {
        lock.lock()
        let session = activeSessions.first(where: { ObjectIdentifier($0) == id.objectIdentifier })
        lock.unlock()
        if let session { end(session) }
    }

    private func sendMessage(type: String, data: [String: Any]) {
        let messageDict: [String: Any] = [
            "type": type,
            "data": data
        ]
        
        do {
            let jsonData = try JSONSerialization.data(withJSONObject: messageDict, options: [])
            // Fork: the Pad and other peers get the Mac's own state and the Quick Share wake-up
            if PeerSharingPolicy.copiedToPeers.contains(type) {
                for peer in connectedDevices where peer.role == .peer {
                    sendData(jsonData, toSession: peer.session)
                }
            }
            sendDataToFirstAvailable(jsonData)
        } catch {
            print("[websocket] Error creating \(type) message: \(error)")
        }
    }

    // MARK: - Outgoing Requests

    func sendDisconnectRequest() {
        sendMessage(type: "disconnectRequest", data: [:])
    }

    func sendQuickShareTrigger() {
        // print("[websocket] Quick Share trigger requested")
        sendMessage(type: "startQuickShare", data: [:])
    }

    func sendRefreshAdbPortsRequest() {
        sendMessage(type: "refreshAdbPorts", data: [:])
    }

    func toggleNotification(for package: String, to state: Bool) {
        guard var app = AppState.shared.androidApps[package] else { return }
        app.listening = state
        AppState.shared.androidApps[package] = app
        AppState.shared.saveAppsToDisk()

        sendMessage(type: "toggleAppNotif", data: ["package": package, "state": "\(state)"])
    }

    func sendBrowseRequest(path: String, showHidden: Bool = false) {
        sendMessage(type: "browseLs", data: ["path": path, "showHidden": showHidden])
    }

    func dismissNotification(id: String) {
        // Fork: a peer's notification goes back to the device it came from
        if sendToNotificationSource(id: id, type: "dismissNotification", data: [:]) { return }
        sendMessage(type: "dismissNotification", data: ["id": id])
    }

    func sendNotificationAction(id: String, name: String, text: String? = nil) {
        var data: [String: Any] = ["id": id, "name": name]
        if let t = text, !t.isEmpty { data["text"] = t }
        if sendToNotificationSource(id: id, type: "notificationAction", data: data) { return }
        sendMessage(type: "notificationAction", data: data)
    }

    // MARK: - Media Controls

    func togglePlayPause() { sendMediaAction("playPause") }
    func skipNext() { sendMediaAction("next") }
    func skipPrevious() { sendMediaAction("previous") }
    func stopMedia() { sendMediaAction("stop") }
    func toggleLike() { sendMediaAction("toggleLike") }
    func like() { sendMediaAction("like") }
    func unlike() { sendMediaAction("unlike") }

    /// Seek Android playback to a specific position (in seconds).
    func seekTo(positionSeconds: Double) {
        let positionMs = Int(positionSeconds * 1000)
        sendMessage(type: "mediaControl", data: ["action": "seekTo", "positionMs": positionMs])
    }

    private func sendMediaAction(_ action: String) {
        sendMessage(type: "mediaControl", data: ["action": action])
    }

    /// Forward a system media command (from MPRemoteCommandCenter) back to Android.
    /// - action: "play", "pause", "playPause", "nextTrack", "previousTrack"
    func sendAndroidMediaControl(action: String) {
        // Map MPRemoteCommandCenter-style names to the Android protocol's action names
        let androidAction: String
        switch action {
        case "play":          androidAction = "play"
        case "pause":         androidAction = "pause"
        case "playPause":     androidAction = "playPause"
        case "nextTrack":     androidAction = "next"
        case "previousTrack": androidAction = "previous"
        default:              androidAction = action
        }
        sendMediaAction(androidAction)
    }

    // MARK: - Volume Controls

    func volumeUp() { sendVolumeAction("volumeUp") }
    func volumeDown() { sendVolumeAction("volumeDown") }
    func toggleMute() { sendVolumeAction("mute") }

    func setVolume(_ volume: Int) {
        sendMessage(type: "volumeControl", data: ["action": "setVolume", "volume": volume])
    }

    private func sendVolumeAction(_ action: String) {
        sendMessage(type: "volumeControl", data: ["action": action])
    }

    func sendMacVolumeUpdate(level: Int) {
        sendMessage(type: "macVolume", data: ["volume": level])
    }

    func sendModifierStatus(status: [String: [String: Any]]) {
        sendMessage(type: "modifierStatus", data: status)
    }

    // MARK: - Device Status (Mac -> Android)

    func sendDeviceStatus(batteryLevel: Int, isCharging: Bool, isPaired: Bool, musicInfo: NowPlayingInfo?, albumArtBase64: String? = nil) {
        var statusDict: [String: Any] = [
            "battery": ["level": batteryLevel, "isCharging": isCharging],
            "isPaired": isPaired
        ]

        if let musicInfo {
            // Fork: the position as of now, stamped now, plus the Mac's clock in milliseconds
            // (sentAt), so a phone whose clock differs from the Mac's still places the bar right.
            // Older phones read elapsedTime and timestamp as before.
            let now = Date()
            let elapsedNow = PlaybackClock.elapsed(
                reported: musicInfo.elapsedTime ?? 0,
                measuredAt: PlaybackClock.date(from: musicInfo.timestamp),
                isPlaying: musicInfo.isPlaying ?? false,
                rate: musicInfo.playbackRate,
                duration: musicInfo.duration,
                now: now
            )
            let stamp = ISO8601DateFormatter()
            stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var musicDict: [String: Any] = [
                "isPlaying": musicInfo.isPlaying ?? false,
                "title": musicInfo.title ?? "",
                "artist": musicInfo.artist ?? "",
                "volume": MacRemoteManager.shared.lastVolumeLevel,
                "isMuted": MacRemoteManager.shared.lastVolumeLevel == 0,
                "likeStatus": "none",
                "elapsedTime": elapsedNow,
                "duration": musicInfo.duration ?? 0,
                "timestamp": stamp.string(from: now),
                "sentAt": PlaybackClock.epochMillis(now),
                "playbackRate": musicInfo.playbackRate ?? 1.0
            ]
            
            if let art = albumArtBase64 {
                musicDict["albumArt"] = art
            }

            // Create lite version for BLE (scaled down and compressed)
            if let artworkData = musicInfo.artworkData, let image = NSImage(data: artworkData) {
                let size = NSSize(width: 80, height: 80)
                let frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
                if let representation = image.bestRepresentation(for: frame, context: nil, hints: nil) {
                    let resizedImage = NSImage(size: size, flipped: false, drawingHandler: { (_) -> Bool in
                        return representation.draw(in: frame)
                    })
                    if let tiff = resizedImage.tiffRepresentation,
                       let bitmap = NSBitmapImageRep(data: tiff),
                       let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.3]) {
                        musicDict["albumArtLite"] = jpegData.base64EncodedString()
                    }
                }
            }
            
            statusDict["music"] = musicDict
        }

        sendMessage(type: "status", data: statusDict)
    }

    // MARK: - Call Control

    /// Executes a call control action on the Android device via ADB.
    /// Maps generic actions (accept, end) to specific ADB key events.
    func sendLockStatus() {
        sendMessage(type: "lockStatus", data: ["isLocked": ScreenLockMonitor.shared.isLocked])
    }

    func sendMacStatusOverBLE() {
        sendLockStatus()
        let batteryLevel: Int
        let isCharging: Bool
        
        if let status = BatteryInfo.fetchStatus() {
            batteryLevel = status.percentage
            isCharging = status.isCharging
        } else {
            batteryLevel = -1 // Desktop Mac
            isCharging = false
        }
        
        let payload = "\(batteryLevel)|\(isCharging ? "1" : "0")"
        if let data = payload.data(using: .utf8) {
            BLECentralManager.shared.write(characteristicUUID: BLEConstants.charMacBattery, data: data)
        }
    }

    func sendCallAction(eventId: String, action: String) {
        let commandAction: String
        switch action.lowercased() {
        case "accept":
            commandAction = "accept"
        case "decline":
            commandAction = "decline"
        case "end":
            commandAction = "end"
        default:
            commandAction = action.lowercased()
        }
        
        // Natively send programmatic control command over WebSocket / BLE sync channel
        sendMessage(type: "callControl", data: ["action": commandAction])
    }
}
