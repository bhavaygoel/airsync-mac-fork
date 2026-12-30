//
//  WebSocketServer+Handlers.swift
//  airsync-mac
//

import Foundation
import Swifter
import CryptoKit
import UserNotifications
import CoreGraphics
import AppKit

extension WebSocketServer {
    
    /// Central router for incoming WebSocket messages.
    /// Decodes message type and dispatches to specific specialized handlers.
    func handleMessage(_ message: Message, session: WebSocketSession) {
        // Handshakes, clipboard sync and peer disconnects are handled by PeerHub for every
        // device. Everything else is accepted from the primary device only.
        let fields = message.data.value as? [String: Any] ?? [:]
        switch peerHub.route(type: message.type.rawValue, fields: fields, from: SessionID(session)) {
        case .handled, .dropped:
            return
        case .passToPrimaryHandlers:
            break
        }
        dispatchFromMainDevice(message)
    }

    /// Messages only the main device may send, over the WebSocket or (fork) Bluetooth.
    func dispatchFromMainDevice(_ message: Message) {
        switch message.type {
        case .device, .clipboardUpdate, .findMac, .clipboardImage:
            // Handled by PeerHub above.
            break
        case .notification:
            handleNotification(message)
        case .callEvent:
            handleCallEvent(message)
            forwardCallEventToPeers(message)
        case .callControlRequest:
            handleCallControlRequest(message)
        case .recentPhotos:
            if let fields = message.data.value as? [String: Any] {
                RecentPhotosStore.shared.receiveList(RecentPhotos.decodeList(fields: fields))
            }
        case .fileReply:
            if let fields = message.data.value as? [String: Any], let reply = DirectFiles.decodeReply(fields: fields) {
                DirectFileSender.shared.handle(reply)
            }
        case .focusState:
            if let fields = message.data.value as? [String: Any], let on = FocusSync.phoneState(fields: fields) {
                FocusFollower.shared.phoneChanged(on: on)
            }
        case .hotspotState:
            if let fields = message.data.value as? [String: Any], let report = PhoneHotspot.report(fields: fields) {
                PhoneHotspotMonitor.shared.update(report)
            }
        case .photoData:
            if let fields = message.data.value as? [String: Any], let result = RecentPhotos.decodePhoto(fields: fields) {
                RecentPhotosStore.shared.receivePhoto(result)
            }
        case .callAudioState:
            if let fields = message.data.value as? [String: Any], let state = CallAudio.phoneState(fields: fields) {
                let micOn = CallAudio.phoneMicStaysOn(fields: fields)
                DispatchQueue.main.async {
                    CallAudioService.shared.phoneReported(on: state.on, failure: state.failure, micOn: micOn)
                }
            }
        case .callDialResult:
            if let fields = message.data.value as? [String: Any], let ok = fields["ok"] as? Bool {
                let failure = (fields["reason"] as? String).flatMap(CallAudio.Failure.init(rawValue:))
                DispatchQueue.main.async { CallAudioService.shared.dialResult(ok: ok, failure: failure) }
            }
        case .callProgress:
            handleCallProgress(message)
        case .notificationActionResponse:
            handleNotificationActionResponse(message)
        case .notificationAction:
            print("[websocket] Warning: received 'notificationAction' from remote (ignored).")
        case .notificationUpdate:
            handleNotificationUpdate(message)
        case .status:
            handleStatusUpdate(message)
        case .lockStatus:
            handleLockStatus(message)
        case .mediaDragStart:
            handleMediaDragStart(message)
        case .mediaGridState:
            handleMediaGridState(message)
        case .dismissalResponse:
            handleDismissalResponse(message)
        case .mediaControlResponse:
            handleMediaControlResponse(message)
        case .appIcons:
            handleAppIcons(message)
        case .macMediaControl:
            handleMacMediaControlRequest(message)
        case .callControlResponse:
            handleCallControlResponse(message)
        case .remoteControl:
            handleRemoteControl(message)
        case .browseData:
            handleBrowseData(message)
        case .userDisconnected:
            handleUserDisconnected()
        case .volumeControl, .macVolume, .toggleAppNotif, .browseLs, .wakeUpRequest, .macMediaControlResponse, .macInfo, .callControl, .pong:
            // Outgoing or unexpected messages
            break
        }
    }

    // MARK: - Private Handlers

    private func handleMediaGridState(_ message: Message) {
        guard let dict = message.data.value as? [String: Any],
              let isOpen = dict["isOpen"] as? Bool else { return }
        DispatchQueue.main.async {
            AppState.shared.isMediaGridOpen = isOpen
        }
    }

    private func handleMediaDragStart(_ message: Message) {
        guard let dict = message.data.value as? [String: Any],
              let path = dict["path"] as? String, !path.isEmpty else { return }
        let name = dict["name"] as? String ?? (path as NSString).lastPathComponent
        let thumbnail = (dict["thumbnail"] as? String)
            .flatMap { Data(base64Encoded: $0) }
            .flatMap { NSImage(data: $0) }
        let sizeFraction = (dict["sizeFraction"] as? NSNumber)?.doubleValue ?? 0
        DispatchQueue.main.async {
            MediaDragCoordinator.shared.announce(path: path, name: name, thumbnail: thumbnail, sizeFraction: CGFloat(sizeFraction))
        }
    }

    private func handleLockStatus(_ message: Message) {
        guard let dict = message.data.value as? [String: Any],
              let isLocked = dict["isLocked"] as? Bool else { return }
        DispatchQueue.main.async {
            AppState.shared.isAndroidLocked = isLocked
        }
    }

    /// Runs upstream's single-device handshake handling for the session PeerHub made primary:
    /// device state, wallpaper, ADB, BLE token. The handshake reply is sent by PeerHub.
    func applyPrimaryHandshake(_ dict: [String: Any]) {
        if let name = dict["name"] as? String,
           let ip = dict["ipAddress"] as? String,
           let port = dict["port"] as? Int {

            if let targetIp = dict["targetIpAddress"] as? String {
                AppState.shared.activeMacIp = targetIp.trimmingCharacters(in: .whitespaces)
            }

            let version = dict["version"] as? String ?? "2.0.0"
            let adbPorts = dict["adbPorts"] as? [String] ?? []
            let deviceId = dict["id"] as? String ?? ""
            // Fork: the main phone's id, so the Mac joins only this phone over Bluetooth
            // (BLEStandbyPolicy). Every paired device shares the Bluetooth key.
            // Only a phone (it lists calls, or lists nothing like a stock app) becomes the
            // Bluetooth main device, so a tablet that was main for a while can't lock the phone
            // out of Bluetooth.
            let listed = dict["capabilities"] as? [String]
            let isPhone = listed == nil || listed?.contains("calls") == true
            if isPhone, !deviceId.isEmpty, BLEStandbyPolicy.reportedID(fields: ["id": deviceId]) != nil {
                UserDefaults.standard.set(deviceId, forKey: BLECentralManager.mainDeviceIDKey)
            }

            WebDAVManager.shared.offer = FileAccessOffer(handshake: dict)
            AppState.shared.device = Device(
                name: name,
                ipAddress: ip,
                port: port,
                version: version,
                adbPorts: adbPorts,
                deviceId: deviceId
            )

            if let isLocked = dict["isLocked"] as? Bool {
                AppState.shared.isAndroidLocked = isLocked
            }

            if let base64 = dict["wallpaper"] as? String {
                AppState.shared.currentDeviceWallpaperBase64 = base64
                UserDefaults.standard.set(base64, forKey: "lastCachedWallpaperBase64")
                
                // Save wallpaper to disk for DeviceCard
                if let id = (dict["id"] as? String).flatMap(ReceivedFileName.identifier),
                   let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) {
                    DispatchQueue.global(qos: .background).async {
                        do {
                            let fileManager = FileManager.default
                            if let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                                let wallpaperDir = appSupport.appendingPathComponent("Wallpapers")
                                if !fileManager.fileExists(atPath: wallpaperDir.path) {
                                    try fileManager.createDirectory(at: wallpaperDir, withIntermediateDirectories: true)
                                }
                                let fileURL = wallpaperDir.appendingPathComponent("\(id).jpg")
                                let fallbackURL = wallpaperDir.appendingPathComponent("last_wallpaper.jpg")
                                try data.write(to: fileURL)
                                try? data.write(to: fallbackURL)
                                print("[websocket] Saved wallpaper for device \(id)")
                            }
                        } catch {
                            print("[websocket] Failed to save wallpaper: \(error)")
                        }
                    }
                }
            }

            if (!AppState.shared.adbConnected && (AppState.shared.adbEnabled || AppState.shared.manualAdbConnectionPending || AppState.shared.wiredAdbEnabled) && AppState.shared.isPlus) {
                let killServer = AppState.shared.userInitiatedAdbConnect || AppState.shared.alwaysKillAdbBeforeConnect
                
                if AppState.shared.wiredAdbEnabled {
                    ADBConnector.getWiredDevices { wiredDevices in
                        let mappedSerial = AppState.shared.selectedWiredSerial ?? AppState.shared.deviceAdbSerials[deviceId]
                        
                        if !wiredDevices.isEmpty {
                            if let mappedSerial = mappedSerial {
                                if let matchedDevice = wiredDevices.first(where: { $0.serial == mappedSerial }) {
                                    DispatchQueue.main.async {
                                        AppState.shared.selectedWiredSerial = matchedDevice.serial
                                        AppState.shared.adbConnected = true
                                        AppState.shared.adbConnectionMode = .wired
                                        AppState.shared.adbConnectionResult = "Connected via Wired ADB (Serial: \(matchedDevice.serial))"
                                        AppState.shared.manualAdbConnectionPending = false
                                        AppState.shared.userInitiatedAdbConnect = false
                                    }
                                } else {
                                    if AppState.shared.adbEnabled || AppState.shared.manualAdbConnectionPending {
                                        ADBConnector.connectToADB(ip: ip, killServer: killServer)
                                    }
                                    DispatchQueue.main.async {
                                        AppState.shared.manualAdbConnectionPending = false
                                        AppState.shared.userInitiatedAdbConnect = false
                                    }
                                }
                            } else {
                                if wiredDevices.count == 1, let singleDevice = wiredDevices.first {
                                    DispatchQueue.main.async {
                                        AppState.shared.deviceAdbSerials[deviceId] = singleDevice.serial
                                        AppState.shared.selectedWiredSerial = singleDevice.serial
                                        AppState.shared.adbConnected = true
                                        AppState.shared.adbConnectionMode = .wired
                                        AppState.shared.adbConnectionResult = "Connected via Wired ADB (Serial: \(singleDevice.serial))"
                                        AppState.shared.manualAdbConnectionPending = false
                                        AppState.shared.userInitiatedAdbConnect = false
                                    }
                                } else {
                                    if AppState.shared.adbEnabled || AppState.shared.manualAdbConnectionPending {
                                        ADBConnector.connectToADB(ip: ip, killServer: killServer)
                                    }
                                    DispatchQueue.main.async {
                                        AppState.shared.manualAdbConnectionPending = false
                                        AppState.shared.userInitiatedAdbConnect = false
                                    }
                                }
                            }
                        } else {
                            if AppState.shared.adbEnabled || AppState.shared.manualAdbConnectionPending {
                                ADBConnector.connectToADB(ip: ip, killServer: killServer)
                            }
                            DispatchQueue.main.async {
                                AppState.shared.manualAdbConnectionPending = false
                                AppState.shared.userInitiatedAdbConnect = false
                            }
                        }
                    }
                } else if AppState.shared.adbEnabled || AppState.shared.manualAdbConnectionPending {
                    // Try wireless connection directly
                    ADBConnector.connectToADB(ip: ip, killServer: killServer)
                    AppState.shared.manualAdbConnectionPending = false
                    AppState.shared.userInitiatedAdbConnect = false
                }
            }

            if let bleToken = dict["bleAuthToken"] as? String {
                let oldToken = UserDefaults.standard.string(forKey: "bleAuthToken")
                UserDefaults.standard.set(bleToken, forKey: "bleAuthToken")
                print("[websocket] Received BLE auth token")
                
                // If token changed or was new, and BLE is enabled, we might want to reconnect
                if oldToken != bleToken && AppState.shared.isBLEEnabled {
                    BLECentralManager.shared.startScanning()
                }
            }

            if UserDefaults.standard.hasPairedDeviceOnce == false {
                UserDefaults.standard.hasPairedDeviceOnce = true
            }
        }
    }

    private func handleNotification(_ message: Message) {
        guard let dict = message.data.value as? [String: Any],
              let notif = makeNotification(from: dict) else { return }
        DispatchQueue.main.async {
            // Fork: the same message may already have come from another device
            guard NotificationDeduplication.shared.admit(notif, source: "main") else { return }
            AppState.shared.addNotification(notif)
        }
    }

    /// Builds a notification from a `notification` message's fields. `id` replaces the device's
    /// own id (fork: peers' notifications are listed under an id that names the device).
    func makeNotification(from dict: [String: Any], id: String? = nil, sourceDevice: String? = nil) -> Notification? {
        if let deviceNid = dict["id"] as? String,
           let title = dict["title"] as? String,
           let body = dict["body"] as? String,
           let app = dict["app"] as? String,
           let package = dict["package"] as? String {
            let priority = dict["priority"] as? String
            var actions: [NotificationAction] = []
            if let arr = dict["actions"] as? [[String: Any]] {
                for a in arr {
                    if let name = a["name"] as? String, let typeStr = a["type"] as? String,
                       let t = NotificationAction.ActionType(rawValue: typeStr) {
                        actions.append(NotificationAction(name: name, type: t))
                    }
                }
            }
            let progress = dict["progress"] as? Int
            let progressMax = dict["progressMax"] as? Int
            let progressIndeterminate = dict["progressIndeterminate"] as? Bool
            let ongoing = dict["ongoing"] as? Bool
            
            var notif = Notification(
                title: title,
                body: body,
                app: app,
                nid: id ?? deviceNid,
                package: package,
                priority: priority,
                actions: actions,
                progress: progress,
                progressMax: progressMax,
                progressIndeterminate: progressIndeterminate,
                ongoing: ongoing
            )
            notif.sourceDevice = sourceDevice
            return notif
        }
        return nil
    }

    /// Fork: a tablet that declares callAlerts shows the phone's incoming call too.
    private func forwardCallEventToPeers(_ message: Message) {
        guard let fields = message.data.value as? [String: Any],
              let json = try? JSONSerialization.data(withJSONObject: ["type": PeerSharingPolicy.callEventType, "data": fields]) else { return }
        for peer in connectedDevices where peer.role == .peer && peer.descriptor.capabilities.contains(.callAlerts) {
            sendData(json, toSession: peer.session)
        }
    }

    /// Fork: Answer, Decline or End pressed on a tablet's call alert.
    private func handleCallControlRequest(_ message: Message) {
        guard let fields = message.data.value as? [String: Any],
              let action = PeerSharingPolicy.callAction(fields: fields) else { return }
        sendCallAction(eventId: "", action: action)
    }

    private func handleCallEvent(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let eventId = dict["eventId"] as? String,
           let number = dict["number"] as? String,
           let normalizedNumber = dict["normalizedNumber"] as? String,
           let directionStr = dict["direction"] as? String,
           let direction = CallDirection(rawValue: directionStr),
           let stateStr = dict["state"] as? String,
           let state = CallState(rawValue: stateStr) {
            
            let contactName = (dict["contactName"] as? String) ?? normalizedNumber
            
            var timestamp: Int64 = 0
            if let ts = dict["timestamp"] as? Int64 {
                timestamp = ts
            } else if let ts = dict["timestamp"] as? Int {
                timestamp = Int64(ts)
            } else if let ts = dict["timestamp"] as? NSNumber {
                timestamp = ts.int64Value
            }
            
            let deviceId = dict["deviceId"] as? String ?? ""
            let contactPhoto = dict["contactPhoto"] as? String
            
            let callEvent = CallEvent(
                eventId: eventId,
                contactName: contactName,
                number: number,
                normalizedNumber: normalizedNumber,
                direction: direction,
                state: state,
                timestamp: timestamp,
                deviceId: deviceId,
                contactPhoto: contactPhoto
            )
            DispatchQueue.main.async {
                AppState.shared.updateCallEvent(callEvent)
            }
        }
    }

    private func handleCallProgress(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let eventId = dict["eventId"] as? String {
            DispatchQueue.main.async {
                AppState.shared.receivedCallProgress(eventId: eventId)
            }
        }
    }

    private func handleStatusUpdate(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let battery = dict["battery"] as? [String: Any],
           let level = battery["level"] as? Int,
           let isCharging = battery["isCharging"] as? Bool,
           let paired = dict["isPaired"] as? Bool,
           let music = dict["music"] as? [String: Any],
           let playing = music["isPlaying"] as? Bool,
           let title = music["title"] as? String,
           let artist = music["artist"] as? String,
           let volume = music["volume"] as? Int,
           let isMuted = music["isMuted"] as? Bool
        {
            let albumArt = (music["albumArt"] as? String) ?? ""
            let likeStatus = (music["likeStatus"] as? String) ?? "none"
            let isBuffering = (music["isBuffering"] as? Bool) ?? false

            // Android sends duration/position in ms; convert to seconds.
            // Using NSNumber because Swift's `as? Double` fails if the JSON parser inferred an Int.
            let durationSec = (music["duration"] as? NSNumber).map { $0.doubleValue / 1000.0 } ?? -1.0
            var positionSec = (music["position"] as? NSNumber).map { $0.doubleValue / 1000.0 } ?? -1.0

            // Timestamp-based position correction:
            // Android includes the wall-clock ms when the position snapshot was taken.
            // We add the elapsed time since then (which includes WiFi transit) to get a
            // much more accurate "current" position — effectively NTP-style compensation.
            // Clamp: only correct for realistic WiFi delays (< 5s). Larger deltas likely
            // indicate clock skew between devices, which would worsen accuracy if applied.
            if positionSec >= 0, playing, !isBuffering,
               let tsMs = music["positionTimestamp"] as? NSNumber {
                let capturedAt = tsMs.doubleValue / 1000.0
                let nowSec = Date().timeIntervalSince1970
                let networkDelta = nowSec - capturedAt
                if networkDelta > -2.0 && networkDelta < 5.0 {
                    positionSec += max(0.0, networkDelta)
                }
            }
            // Clamp to duration to prevent the seekbar going past the end
            if durationSec > 0 && positionSec > durationSec {
                positionSec = durationSec
            }

            let oldTitle = AppState.shared.status?.music?.title

            AppState.shared.status = DeviceStatus(
                battery: .init(level: level, isCharging: isCharging),
                isPaired: paired,
                music: .init(
                    isPlaying: playing,
                    title: title,
                    artist: artist,
                    volume: volume,
                    isMuted: isMuted,
                    albumArt: albumArt,
                    likeStatus: likeStatus,
                    duration: durationSec,
                    position: positionSec,
                    isBuffering: isBuffering
                )
            )

            DispatchQueue.main.async {
                if oldTitle != title {
                    AppState.shared.handleTrackChange()
                } else {
                    AppState.shared.syncMediaPosition(incoming: positionSec)
                }
            }

            // Only publish to macOS Control Center / boringNotch when the user opts in,
            // because it requires a silent background audio track which can cause multipoint
            // Bluetooth headphones to route audio focus to the Mac.
            if UserDefaults.standard.showInControlCenter {
                var npInfo = NowPlayingInfo()
                npInfo.title = title
                npInfo.artist = artist
                npInfo.isPlaying = playing
                if let data = Data(base64Encoded: albumArt) {
                    npInfo.artworkData = data
                }
                // Seekbar: Android sends duration/position in ms; MPNowPlayingInfoCenter needs seconds.
                // positionMs uses optDouble so missing/null safely falls back to -1.
                // NOTE: Use NSNumber because Swift's JSON parser returns an Int type for flat numbers.
                if let nsNum = music["duration"] as? NSNumber, nsNum.doubleValue > 0 {
                    npInfo.duration = nsNum.doubleValue / 1000.0
                }
                if let pMs = music["position"] as? NSNumber, pMs.doubleValue >= 0 {
                    npInfo.elapsedTime = pMs.doubleValue / 1000.0
                }
                NowPlayingPublisher.shared.update(info: npInfo)
            } else {
                // If the setting is off, ensure any previously running session is cleared
                NowPlayingPublisher.shared.clear()
            }
        }
    }

    private func handleAppIcons(_ message: Message) {
        if let dict = message.data.value as? [String: [String: Any]] {
            DispatchQueue.global(qos: .background).async {
                let incomingPackages = Set(dict.keys)
                let existingPackages = Set(AppState.shared.androidApps.keys)

                for (package, details) in dict {
                    guard let name = details["name"] as? String,
                          let iconBase64 = details["icon"] as? String,
                          let systemApp = details["systemApp"] as? Bool,
                          let listening = details["listening"] as? Bool else { continue }

                    var cleaned = iconBase64
                    if let range = cleaned.range(of: "base64,") { cleaned = String(cleaned[range.upperBound...]) }

                    var iconPath: String? = nil
                    if let data = Data(base64Encoded: cleaned), !cleaned.isEmpty,
                       let fileName = ReceivedFileName.identifier(package) {
                        let fileURL = appIconsDirectory().appendingPathComponent("\(fileName).png")
                        do {
                            try data.write(to: fileURL, options: .atomic)
                            iconPath = fileURL.path
                        } catch {
                            print("[websocket] Failed to write icon for \(package): \(error)")
                        }
                    }

                    DispatchQueue.main.async {
                        if var existingApp = AppState.shared.androidApps[package] {
                            existingApp.listening = listening
                            if let newIconPath = iconPath {
                                existingApp.iconUrl = newIconPath
                            }
                            AppState.shared.androidApps[package] = existingApp
                        } else {
                            let app = AndroidApp(
                                packageName: package,
                                name: name,
                                iconUrl: iconPath,
                                listening: listening,
                                systemApp: systemApp
                            )
                            AppState.shared.androidApps[package] = app
                        }
                    }
                }

                let toRemove = existingPackages.subtracting(incomingPackages)
                if !toRemove.isEmpty {
                    DispatchQueue.main.async {
                        var pathsToRemove: [String] = []
                        for pkg in toRemove {
                            if let iconPath = AppState.shared.androidApps[pkg]?.iconUrl {
                                pathsToRemove.append(iconPath)
                            }
                            AppState.shared.androidApps.removeValue(forKey: pkg)
                        }
                        DispatchQueue.global(qos: .background).async {
                            for path in pathsToRemove {
                                try? FileManager.default.removeItem(atPath: path)
                            }
                        }
                    }
                }

                DispatchQueue.main.async {
                    AppState.shared.saveAppsToDisk()
                }
            }
        }
    }

    private func handleBrowseData(_ message: Message) {
        // Error responses also include "items": [], so check for the error first.
        if let error = (message.data.value as? [String: Any])?["error"] as? String {
            DispatchQueue.main.async {
                AppState.shared.browseError = error
                AppState.shared.isBrowsingLoading = false
            }
        } else if let dict = message.data.value as? [String: Any],
           let path = dict["path"] as? String,
           let itemsArray = dict["items"] as? [[String: Any]] {
            
            var items: [FileBrowserItem] = []
            for itemDict in itemsArray {
                let name = itemDict["name"] as? String ?? ""
                let isDir = itemDict["isDir"] as? Bool ?? false
                let size = (itemDict["size"] as? Int64) ?? Int64(itemDict["size"] as? Int ?? 0)
                let timeValue = (itemDict["time"] as? Int64) ?? Int64(itemDict["time"] as? Int ?? 0)
                
                if !name.isEmpty {
                    items.append(FileBrowserItem(name: name, isDir: isDir, size: size, time: timeValue))
                }
            }
            
            DispatchQueue.main.async {
                AppState.shared.browsePath = path
                AppState.shared.browseItems = items
                AppState.shared.browseError = nil
                AppState.shared.isBrowsingLoading = false
            }
        }
    }

    private func handleRemoteControl(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let action = dict["action"] as? String {
            #if DEBUG
            print("[WebSocketServer] Received remote action: \(action)")
            #endif
            
            switch action {
            case "keypress":
                if let code = dict["keycode"] as? Int {
                    let modifiers = dict["modifiers"] as? [String] ?? []
                    MacRemoteManager.shared.simulateKeyCode(code, modifiers: modifiers)
                }
            case "type":
                if let text = dict["text"] as? String {
                    let modifiers = dict["modifiers"] as? [String] ?? []
                    MacRemoteManager.shared.simulateText(text, modifiers: modifiers)
                }
            case "arrow_up": MacRemoteManager.shared.simulateKey(.upArrow)
            case "arrow_down": MacRemoteManager.shared.simulateKey(.downArrow)
            case "arrow_left": MacRemoteManager.shared.simulateKey(.leftArrow)
            case "arrow_right": MacRemoteManager.shared.simulateKey(.rightArrow)
            case "enter": MacRemoteManager.shared.simulateKey(.enter)
            case "space": MacRemoteManager.shared.simulateKey(.space)
            case "escape": MacRemoteManager.shared.simulateKey(.escape)
            case "vol_up": MacRemoteManager.shared.increaseVolume()
            case "vol_down": MacRemoteManager.shared.decreaseVolume()
            case "vol_mute": MacRemoteManager.shared.toggleMute()
            case "vol_set":
                if let value = dict["value"] as? Int {
                    MacRemoteManager.shared.setVolume(value)
                }
            // Fork: the phone's player buttons. A simulated media key needs the Accessibility
            // permission, which a self-compiled app loses on each rebuild, and then nothing
            // happens. media-control (already used for now playing) needs no permission.
            case "media_play_pause", "media_next", "media_prev":
                print("[remote] \(action) from the phone")
                if NowPlayingCLI.shared.isHelperInstalled {
                    switch action {
                    case "media_next": NowPlayingCLI.shared.next()
                    case "media_prev": NowPlayingCLI.shared.previous()
                    default: NowPlayingCLI.shared.toggle()
                    }
                } else {
                    switch action {
                    case "media_next": MacRemoteManager.shared.simulateMediaKey(.next)
                    case "media_prev": MacRemoteManager.shared.simulateMediaKey(.previous)
                    default: MacRemoteManager.shared.simulateMediaKey(.playPause)
                    }
                }
            case "mouse_move":
                // Whole-number deltas (e.g. 3.0 sent as 3) decode as Int, so read them as NSNumber.
                if let dx = (dict["dx"] as? NSNumber)?.doubleValue, let dy = (dict["dy"] as? NSNumber)?.doubleValue {
                    MacRemoteManager.shared.simulateMouseRelativeMove(dx: CGFloat(dx), dy: CGFloat(dy))
                }
            case "mouse_click":
                if let buttonStr = dict["button"] as? String, let isDown = dict["isDown"] as? Bool {
                    let button: CGMouseButton
                    switch buttonStr {
                    case "right": button = .right
                    case "center": button = .center
                    default: button = .left
                    }
                    MacRemoteManager.shared.simulateMouseClick(button: button, isDown: isDown)
                }
            case "mouse_scroll":
                // Whole-number deltas (e.g. 3.0 sent as 3) decode as Int, so read them as NSNumber.
                if let dx = (dict["dx"] as? NSNumber)?.doubleValue, let dy = (dict["dy"] as? NSNumber)?.doubleValue {
                    MacRemoteManager.shared.simulateMouseScroll(dx: CGFloat(dx), dy: CGFloat(dy))
                }
            case "lock_screen":
                MacRemoteManager.shared.lockScreen()
            case "screensaver":
                MacRemoteManager.shared.startScreensaver()
            case "brightness_up":
                MacRemoteManager.shared.increaseBrightness()
            case "brightness_down":
                MacRemoteManager.shared.decreaseBrightness()
            case "display_sleep":
                MacShortcutsService.shared.sleepDisplay()
            case "run_shortcut":
                // Only shortcuts ticked in Settings › Sync › Remote Controls run.
                if let name = dict["name"] as? String {
                    MacShortcutsService.shared.runShortcut(named: name)
                }
            default: break
            }
        }
    }

    func handleMacMediaControlRequest(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let action = dict["action"] as? String {
            handleMediaControl(action: action)
        }
    }

    func handleMediaControl(action: String) {
        switch action {
        case "play": NowPlayingCLI.shared.play()
        case "pause": NowPlayingCLI.shared.pause()
        case "previous": NowPlayingCLI.shared.previous()
        case "next": NowPlayingCLI.shared.next()
        case "stop": NowPlayingCLI.shared.stop()
        case "playPause": NowPlayingCLI.shared.toggle()
        default: break
        }
        sendMacMediaControlResponse(action: action, success: true)
    }
    
    func handleVolumeControl(action: String) {
        switch action {
        case "up", "vol_up": MacRemoteManager.shared.increaseVolume()
        case "down", "vol_down": MacRemoteManager.shared.decreaseVolume()
        case "mute", "vol_mute": MacRemoteManager.shared.toggleMute()
        default: break
        }
    }

    private func handleNotificationUpdate(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let nid = dict["id"] as? String {
            if let action = dict["action"] as? String, action.lowercased() == "dismiss" || dict["dismissed"] as? Bool == true {
                DispatchQueue.main.async {
                    if AppState.shared.notifications.contains(where: { $0.nid == nid }) {
                        AppState.shared.removeNotificationById(nid)
                    }
                    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [nid])
                }
            }
        }
    }

    private func handleNotificationActionResponse(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let id = dict["id"] as? String,
           let action = dict["action"] as? String,
           let success = dict["success"] as? Bool {
            print("[websocket] Notification action response id=\(id) action=\(action) success=\(success)")
        }
    }

    private func handleDismissalResponse(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let id = dict["id"] as? String,
           let success = dict["success"] as? Bool {
            print("[websocket] Dismissal \(success ? "succeeded" : "failed") for notification id: \(id)")
        }
    }

    private func handleMediaControlResponse(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let action = dict["action"] as? String,
           let success = dict["success"] as? Bool {
            print("[websocket] Media control \(action) \(success ? "succeeded" : "failed")")
        }
    }

    private func handleUserDisconnected() {
        DispatchQueue.main.async {
            AppState.shared.disconnectDevice(manual: true)
        }
    }

    private func handleCallControlResponse(_ message: Message) {
        if let dict = message.data.value as? [String: Any],
           let action = dict["action"] as? String,
           let success = dict["success"] as? Bool {
            let msg = dict["message"] as? String ?? ""
            print("[websocket] Call control \(action) \(success ? "succeeded" : "failed"): \(msg)")
        }
    }

    // MARK: - Outgoing Responses

    private func sendMacMediaControlResponse(action: String, success: Bool) {
        let payload: [String: Any] = ["type": "macMediaControlResponse", "data": ["action": action, "success": success]]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
            print("[websocket] Failed to encode macMediaControlResponse")
            return
        }
        sendDataToFirstAvailable(data)
    }

    /// The `macInfo` message every device waits for before it treats the link as connected.
    func macInfoMessageData() -> Data? {
        let macName = AppState.shared.myDevice?.name ?? (Host.current().localizedName ?? "My Mac")
        let categoryTypeRaw = DeviceTypeUtil.deviceTypeDescription()
        let exactDeviceNameRaw = DeviceTypeUtil.deviceFullDescription()
        let categoryType = categoryTypeRaw.isEmpty ? "Mac" : categoryTypeRaw
        let exactDeviceName = exactDeviceNameRaw.isEmpty ? categoryType : exactDeviceNameRaw
        let isPlusSubscription = AppState.shared.isPlus
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.0"
        let savedAppPackages = Array(AppState.shared.androidApps.keys)

        let modelId = DeviceTypeUtil.modelIdentifier()
        let macInfo = MacInfo(
            name: macName,
            modelIdentifier: modelId,
            categoryType: categoryType,
            exactDeviceName: exactDeviceName,
            isPlusSubscription: isPlusSubscription,
            version: appVersion,
            savedAppPackages: savedAppPackages,
            isLocked: ScreenLockMonitor.shared.isLocked
        )

        do {
            let jsonData = try JSONEncoder().encode(macInfo)
            if var jsonDict = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                jsonDict["model"] = modelId
                jsonDict["type"] = categoryType
                jsonDict["isPlus"] = isPlusSubscription
                // Fork: shortcuts the user allowed devices to run (remoteControl run_shortcut).
                jsonDict["shortcuts"] = MacShortcutsService.shared.namesForDevices

                let messageDict: [String: Any] = [
                    "type": "macInfo",
                    "data": jsonDict
                ]

                return try JSONSerialization.data(withJSONObject: messageDict, options: [])
            }
        } catch {
            print("[websocket] Error creating mac info response: \(error)")
        }
        return nil
    }
}
