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
        activeSessions.forEach { writeEncrypted(Data(message.utf8), to: $0) }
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
        writeEncrypted(data, to: session)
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
        writeEncrypted(data, to: session)
        return true
    }

    /// Closes one session with a WebSocket close frame. The device sees a normal close.
    func closeSession(_ id: SessionID) {
        lock.lock()
        defer { lock.unlock() }
        activeSessions.first(where: { ObjectIdentifier($0) == id.objectIdentifier })?.writeCloseFrame()
    }

    /// Callers hold `lock`.
    private func writeEncrypted(_ data: Data, to session: WebSocketSession) {
        // Fork: never in the clear. Without a key (or if sealing fails) nothing is written.
        guard let key = symmetricKey, let encrypted = encryptData(data, using: key) else {
            print("[websocket] Not sent: no key to encrypt with")
            return
        }
        session.writeText(encrypted)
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
            let sent = sendDataToFirstAvailable(jsonData)
            // Older layout: one characteristic per kind of message, for phones without section 22c
            if !sent && BLECentralManager.shared.isAuthenticated && !BLECentralManager.shared.supportsMessages {
                sendOverBLE(type: type, data: data)
            }
        } catch {
            print("[websocket] Error creating \(type) message: \(error)")
        }
    }

    private func sendOverBLE(type: String, data: [String: Any]) {
        print("[ble] Sending message over BLE: \(type)")
        switch type {
        case "notificationAction":
            if let id = data["id"] as? String, let name = data["name"] as? String {
                let text = data["text"] as? String ?? ""
                let payload = "\(id)|\(name)|\(text)"
                BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charNotificationAction, payload: payload)
            }
        case "mediaControl":
            if let action = data["action"] as? String {
                BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMediaControl, payload: action)
            }
        case "volumeControl":
            if let action = data["action"] as? String {
                if action == "setVolume", let volume = data["volume"] as? Int {
                    let payload = "setVolume|\(volume)"
                    BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMediaControl, payload: payload)
                } else {
                    BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMediaControl, payload: action)
                }
            }
        case "callControl":
            if let action = data["action"] as? String {
                let bleAction: String
                switch action {
                case "accept": bleAction = "callAccept"
                case "decline": bleAction = "callDecline"
                case "end": bleAction = "callEnd"
                default: bleAction = action
                }
                BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMediaControl, payload: bleAction)
            }
        case "clipboardUpdate":
            if let content = data["content"] as? String {
                BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charClipboardDataWrite, payload: content)
            }
        case "dismissNotification":
            if let id = data["id"] as? String {
                BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charNotificationDismiss, payload: id)
            }
        case "lockStatus":
            let isLocked = data["isLocked"] as? Bool ?? false
            BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMediaControl, payload: "lockStatus|\(isLocked ? "1" : "0")")
        case "status":
            // Handle status over BLE
            if let battery = data["battery"] as? [String: Any],
               let level = battery["level"] as? Int,
               let charging = battery["isCharging"] as? Bool {
                let payload = [String(level), charging ? "1" : "0"].joined(separator: BLEConstants.delimiter)
                BLECentralManager.shared.write(characteristicUUID: BLEConstants.charMacBattery, data: payload.data(using: .utf8)!)
            }
            // For media status
            if let music = data["music"] as? [String: Any] {
                let isPlaying = music["isPlaying"] as? Bool ?? false
                let title = music["title"] as? String ?? ""
                let artist = music["artist"] as? String ?? ""
                let volume = music["volume"] as? Int ?? 0
                let isMuted = music["isMuted"] as? Bool ?? false
                let likeStatus = music["likeStatus"] as? String ?? "none"
                let albumArt = music["albumArtLite"] as? String ?? "" // Use lite version for BLE
                
                let payload = [
                    isPlaying ? "1" : "0",
                    title,
                    artist,
                    String(volume),
                    isMuted ? "1" : "0",
                    likeStatus,
                    albumArt
                ].joined(separator: BLEConstants.delimiter)
                
                BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMacMediaState, payload: payload)
            }
        case "toggleAppNotif":
            if let package = data["package"] as? String, let state = data["state"] as? String {
                let payload = "toggleNotif|\(package)|\(state)"
                BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMediaControl, payload: payload)
            }
        case "disconnectRequest":
            BLECentralManager.shared.writeChunked(characteristicUUID: BLEConstants.charMediaControl, payload: "manual_disconnect")
        default:
            print("[ble] No BLE mapping for type: \(type)")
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
        
        // Also send via BLE
        BLETransportBridge.shared.sendMediaControl(action)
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
        
        // Map volume actions to media actions or specific BLE writes if needed
        // For now, only media control is explicitly in the BLE protocol
        if action == "volumeUp" {
            BLETransportBridge.shared.sendMediaControl("volUp")
        } else if action == "volumeDown" {
            BLETransportBridge.shared.sendMediaControl("volDown")
        }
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
