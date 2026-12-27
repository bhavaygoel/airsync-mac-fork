//
//  Message.swift
//  airsync-mac
//
//  Created by Sameera Sandakelum on 2025-07-29.
//
import Foundation

enum MessageType: String, Codable {
    case device
    case macInfo
    case notification
    case notificationAction
    case notificationActionResponse
    case notificationUpdate
    case status
    case lockStatus
    case mediaDragStart
    case mediaGridState
    case dismissalResponse
    case mediaControlResponse
    case macMediaControl
    case macMediaControlResponse
    case appIcons
    case clipboardUpdate
    case callEvent = "call_event"
    case callProgress = "call_progress"
    case callControl
    case callControlResponse
    // wake up / quick connect
    case wakeUpRequest
    // sent by Android right before it closes the socket for a user-initiated disconnect
    case userDisconnected
    case pong
    // remote control (Mac)
    case remoteControl
    case volumeControl // outgoing from Mac (legacy/other direction)
    case macVolume     // outgoing from Mac
    case toggleAppNotif // outgoing from Mac
    // file browser
    case browseLs
    case browseData
    // fork: a device asks the Mac to ring (handled by PeerHub)
    case findMac
    // fork: an image on a device's clipboard (handled by PeerHub)
    case clipboardImage
    // fork: the Pad's Answer/Decline on a call alert, forwarded to the phone as callControl
    case callControlRequest
    // fork: the phone's newest photos and one photo in full (RecentPhotos.swift)
    case recentPhotos
    case photoData
    // fork: the phone's Do Not Disturb (FocusSync.swift)
    case focusState
    // fork: whether the phone's hotspot is on (PhoneHotspot.swift)
    case hotspotState
    // fork: the phone's answers while the Mac sends it a file (DirectFiles.swift)
    case fileReply
    // fork: whether the phone is sending a call's audio (CallAudio.swift)
    case callAudioState
    case callDialResult
}

struct Message: Codable {
    let type: MessageType
    let data: CodableValue
}
