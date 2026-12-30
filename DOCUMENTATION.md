# AirSync API and WebSocket Protocol Specification

## Overview

This document provides complete technical specifications for the AirSync protocol, enabling developers to build server implementations, client libraries, and command-line tools for any operating system. AirSync uses a WebSocket-based protocol for real-time bidirectional communication between Mac and Android devices.

**Protocol:** WebSocket (RFC 6455)
**Encryption:** AES-256-GCM
**Message Format:** JSON
**Default Port:** 5297
**Endpoint:** `/socket`

---

## Table of Contents

1. [Quick Start](#quick-start)
2. [Authentication and Connection Flow](#authentication-and-connection-flow)
3. [Encryption](#encryption)
4. [Message Protocol](#message-protocol)
5. [Message Types Reference](#message-types-reference)
6. [File Transfer Protocol](#file-transfer-protocol)
7. [Implementation Examples](#implementation-examples)
8. [Implementation Guide](#implementation-guide)
9. [Quick Reference](#quick-reference)

---

## Quick Start

### Connection Sequence

1. Connect WebSocket client to `ws://<mac_ip>:5297/socket`
2. Send `device` message with device information
3. Receive `macInfo` response from server
4. Connection ready for bidirectional communication

### First Message (Device)

```json
{
  "type": "device",
  "data": {
    "name": "My Device",
    "ipAddress": "192.168.1.100",
    "port": 8090,
    "version": "2.0.0"
  }
}
```

### Common Commands

Control media playback:

```json
{"type": "mediaControl", "data": {"action": "play"}}
{"type": "mediaControl", "data": {"action": "next"}}
```

Adjust volume:

```json
{"type": "volumeControl", "data": {"action": "volumeUp"}}
{"type": "volumeControl", "data": {"action": "setVolume", "volume": 50}}
```

---

## Authentication and Connection Flow

### Device Discovery

An Android client discovers the Mac server through one of three methods:

- Bonjour (mDNS) service discovery on the local network
- Manual IP and port entry provided by the user
- Quick Connect using previous connection history stored locally

### WebSocket Connection Establishment

The client initiates a WebSocket connection:

```
ws://<mac_ip>:<port>/socket
```

The connection follows this sequence:

1. Client sends WebSocket HTTP upgrade request
2. Server accepts and assigns a WebSocketSession
3. Server loads/generates symmetric encryption key (if encryption enabled)
4. Client sends initial `device` message with device information
5. Server responds with `macInfo` message containing Mac details
6. Connection established and ready for bidirectional communication

### License Verification

License status is tracked internally by the Mac server through the device's pairing history and subscription status. On initial connection, the `hasPairedDeviceOnce` flag is set. Plus features are verified through `AppState.shared.isPlus`.

---

## Encryption

> **Fork:** this section describes upstream's format, which sealed every message with the pairing key itself. The fork doesn't accept or send it any more. Its WebSocket starts with a handshake and seals messages with keys of that one connection: see [section 22d](#22d-wi-fi-encryption-fork). The key in the QR code is unchanged.

AirSync implements optional end-to-end encryption using AES-256-GCM, a NIST-approved authenticated encryption algorithm.

### Key Management

On first startup, the server generates a 256-bit symmetric key that is:

- Persisted in the login Keychain in Base64 format (fork; upstream kept it in UserDefaults under "encryptionKey", and a key found there is moved). If the user or macOS refuses to hand it over, the server has no key and accepts no device until it is allowed; it never makes a new key in that case
- Reloaded on subsequent server startups
- Can be reset programmatically via `resetSymmetricKey()`

### Encryption and Decryption Process

All messages are encrypted using the same symmetric key. The encryption process generates a unique 96-bit nonce for each message:

**Encryption flow:**

```
plaintext → UTF-8 encode → AES-256-GCM seal (generates nonce)
→ combined (nonce + ciphertext + authentication tag) → Base64 encode → send
```

**Decryption flow:**

```
received → Base64 decode → AES-256-GCM unseal → UTF-8 decode → plaintext
```

### Retrieving the Encryption Key

```swift
func getSymmetricKeyBase64() -> String?
```

### Python Encryption Implementation

```python
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
import os
import base64

def encrypt_message(message: str, key_base64: str) -> str:
    key = base64.b64decode(key_base64)
    nonce = os.urandom(12)  # 96-bit nonce
    cipher = AESGCM(key)
    ciphertext = cipher.encrypt(nonce, message.encode(), None)
    combined = nonce + ciphertext  # includes tag
    return base64.b64encode(combined).decode()

def decrypt_message(encrypted_base64: str, key_base64: str) -> str:
    key = base64.b64decode(key_base64)
    combined = base64.b64decode(encrypted_base64)
    nonce = combined[:12]
    ciphertext = combined[12:]
    cipher = AESGCM(key)
    plaintext = cipher.decrypt(nonce, ciphertext, None)
    return plaintext.decode()
```

### JavaScript/Node.js Encryption Implementation

```javascript
const crypto = require("crypto");

function encryptMessage(message, keyBase64) {
  const key = Buffer.from(keyBase64, "base64");
  const nonce = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, nonce);

  let encrypted = cipher.update(message, "utf8", "binary");
  encrypted += cipher.final("binary");

  const tag = cipher.getAuthTag();
  const combined = Buffer.concat([
    nonce,
    Buffer.from(encrypted, "binary"),
    tag,
  ]);
  return combined.toString("base64");
}

function decryptMessage(encryptedBase64, keyBase64) {
  const key = Buffer.from(keyBase64, "base64");
  const combined = Buffer.from(encryptedBase64, "base64");

  const nonce = combined.slice(0, 12);
  const ciphertext = combined.slice(12, -16);
  const tag = combined.slice(-16);

  const decipher = crypto.createDecipheriv("aes-256-gcm", key, nonce);
  decipher.setAuthTag(tag);

  let decrypted = decipher.update(ciphertext, "binary", "utf8");
  decrypted += decipher.final("utf8");

  return decrypted;
}
```

---

## Message Protocol

### General Message Structure

All messages follow a consistent JSON structure:

```json
{
  "type": "<MessageType>",
  "data": {}
}
```

The `type` field specifies the message category, and the `data` object contains type-specific fields.

### Message Transmission

Upstream, when encryption is enabled (fork: section 22d):

```
JSON string → UTF-8 encode → AES-256-GCM encrypt → Base64 encode → WebSocket text frame
```

When encryption is disabled:

```
JSON string → WebSocket text frame
```

### Message Types Summary

| Type                         | Direction     | Purpose                                 |
| ---------------------------- | ------------- | --------------------------------------- |
| `device`                     | Android → Mac | Device identification and handshake     |
| `macInfo`                    | Mac → Android | Mac device information and capabilities |
| `notification`               | Android → Mac | Push notification event                 |
| `notificationAction`         | Mac → Android | User interaction with notification      |
| `notificationActionResponse` | Android → Mac | Result of notification action           |
| `notificationUpdate`         | Android → Mac | Notification state change               |
| `status`                     | Android → Mac | Device status: battery, music, pairing  |
| `dismissalResponse`          | Android → Mac | Notification dismissal confirmation     |
| `mediaControl`               | Mac → Android | Android media playback control          |
| `mediaControlResponse`       | Android → Mac | Media control execution result          |
| `macMediaControl`            | Android → Mac | Mac media playback control              |
| `macMediaControlResponse`    | Mac → Android | Mac media control result                |
| `volumeControl`              | Mac → Android | Device volume adjustment                |
| `appIcons`                   | Android → Mac | Application list with icons             |
| `clipboardUpdate`            | Android → Mac | Clipboard content synchronization       |
| `fileTransferInit`           | Either        | Initiate file transfer session          |
| `fileChunk`                  | Either        | File data chunk in Base64               |
| `fileChunkAck`               | Either        | Acknowledge received chunk              |
| `fileTransferComplete`       | Either        | File transfer completion signal         |
| `transferVerified`           | Either        | Checksum verification result            |
| `wakeUpRequest`              | Mac → Android | Wake device from sleep                  |
| `toggleAppNotif`             | Mac → Android | Enable/disable app notifications        |
| `disconnectRequest`          | Mac → Android | Request graceful disconnection          |

---

## Message Types Reference

### 1. Device Message

**Direction:** Android → Mac (Required first message)

**Purpose:** Device identification and connection handshake

```json
{
  "type": "device",
  "data": {
    "name": "Pixel 6 Pro",
    "ipAddress": "192.168.1.100",
    "port": 8090,
    "version": "2.0.0",
    "wallpaper": "[optional base64 image data]"
  }
}
```

This message must be sent immediately after connection establishment. The server automatically responds with a `macInfo` message.

#### Multiple devices (fork)

More than one device can be connected at once. Every device that sends a valid `device` message gets its own `macInfo` reply.

- The first device to connect is the **primary**. It keeps every feature (notifications, calls, media, mirroring, ADB).
- Any other device, identified by a different `id`, joins as a **peer**. A peer takes part in clipboard sync only: the Mac accepts `device`, `clipboardUpdate`, `userDisconnected` and `status` from it and drops every other message type. From a peer's `status` the Mac reads `battery` only (shown in the menu bar's device list, with a low-battery alert at 20%).
- The Mac remembers the device picked with **Make Main Device** by its `id`. When that device handshakes while another one is main, it takes the role back and the other becomes a peer; nobody is disconnected. Until one is picked, the last phone that was main is preferred.
- The same `id` connecting again replaces its old session. For the primary this happens only when it connects on a private-network address; a second non-local session of the primary is ignored, as before.
- A session that has not sent `device` may not send anything else.

Optional fields a client may add to `data` (stock Android clients send neither):

| Field | Type | Meaning | Default when missing |
| --- | --- | --- | --- |
| `id` | string | Stable device id. Needed to be told apart from other devices. | treated as the primary device |
| `platform` | string | `android`, `windows`, `linux`, … | `android` |
| `capabilities` | string[] | Any of `clipboardText`, `clipboardImage`, `notifications`, `mirroring`, `calls`, `media`, `findDevice`. A device without `clipboardText` gets no clips and its clips are ignored; likewise for `clipboardImage`. | all of them except `clipboardImage` and `findDevice` |

---

### 2. MacInfo Message

**Direction:** Mac → Android

**Purpose:** Provide Mac device information and capabilities

```json
{
  "type": "macInfo",
  "data": {
    "name": "Sameera's MacBook Pro",
    "categoryType": "MacBook Pro",
    "exactDeviceName": "MacBook Pro (14-inch, 2023)",
    "model": "MacBook Pro (14-inch, 2023)",
    "type": "MacBook Pro",
    "isPlus": true,
    "isPlusSubscription": true,
    "savedAppPackages": ["com.spotify", "com.apple.music"]
  }
}
```

---

### 3. Notification Message

**Direction:** Android → Mac

**Purpose:** Deliver push notification from Android device

```json
{
  "type": "notification",
  "data": {
    "id": "n_12345",
    "title": "Message from John",
    "body": "Hey, how are you?",
    "app": "WhatsApp",
    "package": "com.whatsapp",
    "nid": "notif_uuid_string",
    "actions": [
      {
        "name": "reply",
        "type": "reply"
      },
      {
        "name": "dismiss",
        "type": "button"
      }
    ]
  }
}
```

---

### 4. Notification Action

**Direction:** Mac → Android

**Purpose:** User interacts with notification through Mac UI

```json
{
  "type": "notificationAction",
  "data": {
    "id": "n_12345",
    "name": "reply",
    "text": "Thanks, I'm doing great!"
  }
}
```

For button-only actions without reply text:

```json
{
  "type": "notificationAction",
  "data": {
    "id": "n_12345",
    "name": "dismiss"
  }
}
```

---

### 5. Notification Action Response

**Direction:** Android → Mac

**Purpose:** Confirm that notification action was processed successfully

```json
{
  "type": "notificationActionResponse",
  "data": {
    "id": "n_12345",
    "action": "reply",
    "success": true,
    "message": "Reply sent successfully"
  }
}
```

---

### 6. Notification Update

**Direction:** Android → Mac

**Purpose:** Signal notification state change such as dismissal on Android

```json
{
  "type": "notificationUpdate",
  "data": {
    "id": "n_12345",
    "action": "dismiss",
    "dismissed": true
  }
}
```

---

### 7. Status Message

**Direction:** Android → Mac

**Purpose:** Report device state: battery level, music playback status, and pairing information

```json
{
  "type": "status",
  "data": {
    "isPaired": true,
    "battery": {
      "level": 85,
      "isCharging": true
    },
    "music": {
      "isPlaying": true,
      "title": "Bohemian Rhapsody",
      "artist": "Queen",
      "volume": 75,
      "isMuted": false,
      "albumArt": "data:image/png;base64,iVBORw0KG...",
      "likeStatus": "liked"
    }
  }
}
```

---

### 8. Media Control

**Direction:** Mac → Android

**Purpose:** Control playback on Android device

```json
{
  "type": "mediaControl",
  "data": {
    "action": "play"
  }
}
```

Supported actions:

- `play` - Start playback
- `pause` - Pause playback
- `playPause` - Toggle play/pause
- `next` - Skip to next track
- `previous` - Go to previous track
- `stop` - Stop playback
- `like` - Mark current track as liked
- `unlike` - Remove like from current track
- `toggleLike` - Toggle like status

---

### 9. Media Control Response

**Direction:** Android → Mac

**Purpose:** Confirm execution of media control command

```json
{
  "type": "mediaControlResponse",
  "data": {
    "action": "play",
    "success": true
  }
}
```

---

### 10. Mac Media Control

**Direction:** Android → Mac

**Purpose:** Control Mac media playback

```json
{
  "type": "macMediaControl",
  "data": {
    "action": "play"
  }
}
```

Supported actions: `play`, `pause`, `previous`, `next`, `stop`

---

### 11. Mac Media Control Response

**Direction:** Mac → Android

**Purpose:** Confirm execution of Mac media control command

```json
{
  "type": "macMediaControlResponse",
  "data": {
    "action": "play",
    "success": true
  }
}
```

---

### 12. Volume Control

**Direction:** Mac → Android

**Purpose:** Adjust device volume or mute status

```json
{
  "type": "volumeControl",
  "data": {
    "action": "volumeUp"
  }
}
```

Supported actions:

- `volumeUp` - Increase volume
- `volumeDown` - Decrease volume
- `mute` - Mute device
- `setVolume` - Set specific volume level (requires `volume` field 0-100)

Example with specific volume level:

```json
{
  "type": "volumeControl",
  "data": {
    "action": "setVolume",
    "volume": 50
  }
}
```

---

### 13. App Icons

**Direction:** Android → Mac

**Purpose:** Deliver app list with metadata and icons

```json
{
  "type": "appIcons",
  "data": {
    "com.spotify": {
      "name": "Spotify",
      "icon": "iVBORw0KGgoAAAANSUhEUgAA...",
      "systemApp": false,
      "listening": true
    },
    "com.whatsapp": {
      "name": "WhatsApp",
      "icon": "iVBORw0KGgoAAAANSUhEUgAA...",
      "systemApp": false,
      "listening": true
    }
  }
}
```

Fields:

- `icon` - Base64-encoded PNG image
- `systemApp` - Boolean indicating if this is a system application
- `listening` - Boolean indicating if notifications are enabled for this app

---

### 14. Clipboard Update

**Direction:** Both ways

**Purpose:** Synchronize clipboard content

```json
{
  "type": "clipboardUpdate",
  "data": {
    "text": "Clipboard content here",
    "sensitive": true
  }
}
```

`sensitive` is optional and only sent when true (passwords, one-time codes). Sensitive text is never logged or shown in a notification, never sent over Bluetooth, and is wiped from the Mac clipboard after 90 seconds.

The Mac checks its own clipboard every 0.5 seconds. It sends Mac clips over Bluetooth only when no device is reachable over the WebSocket (never both). Its "Clipboard updated" notification names the source device but not the text.

With several devices connected the Mac relays: a clip from any device is written to the Mac clipboard and sent, with the same `sensitive` flag, to every other device that has the `clipboardText` capability, never back to its source. A clip copied on the Mac goes to every such device. The Mac drops a clip whose text matches the one it handled less than 3 seconds earlier, so devices echoing a received clip cannot start a loop. Text over 1,000,000 bytes is dropped.

---

### 15. Toggle App Notifications

**Direction:** Mac → Android

**Purpose:** Enable or disable notifications for a specific application

```json
{
  "type": "toggleAppNotif",
  "data": {
    "package": "com.spotify",
    "state": true
  }
}
```

---

### 16. Dismiss Notification

**Direction:** Mac → Android

**Purpose:** Dismiss a notification on the Android device

```json
{
  "type": "dismissNotification",
  "data": {
    "id": "n_12345"
  }
}
```

---

### 17. Dismissal Response

**Direction:** Android → Mac

**Purpose:** Confirm dismissal of notification

```json
{
  "type": "dismissalResponse",
  "data": {
    "id": "n_12345",
    "success": true
  }
}
```

---

### 18. Disconnect Request

**Direction:** Mac → Android

**Purpose:** Request graceful disconnection from the server

```json
{
  "type": "disconnectRequest",
  "data": {}
}
```

---

### 18b. Clipboard Image (fork)

**Direction:** Both ways, only with devices that list `clipboardImage` in their handshake `capabilities`

```json
{"type": "clipboardImage", "data": {"mime": "image/png", "image": "<base64>"}}
```

`mime` is `image/png` or `image/jpeg`, and must match the data's own header. An optional `"origin": "screenshot"` marks a screenshot the device took: the Mac saves it to `~/Pictures/AirSync` and copies it to its clipboard (both can be turned off) and does not relay it to other devices. Without `origin` (or with `clipboard`) the image is a copied image. The decoded image is at most 5 MB; the Mac sends PNG screenshots as they are when they fit and otherwise re-encodes as JPEG, lowering quality and then size until it fits. Larger images should go by Quick Share. The Mac relays an image from one device to the other image-capable devices, drops the same image seen within 3 seconds, and never logs image data.

---

### 18c. USB connection (fork)

With **Settings › Sync › Sync over USB cable** on, the Mac runs `adb -s <serial> reverse tcp:<port> tcp:<port>` for every device plugged in with USB debugging, checking every 10 seconds. A device can then reach the sync server at `ws://127.0.0.1:<port>/socket` through the cable and should try that address first. The Mac treats `127.0.0.1` as a local address, so a USB session can replace the same device's Wi-Fi session. Nothing else changes in the protocol.

---

### 19. Find Device and Find Mac (fork)

**Direction:** Mac → device (`findDevice`, `findMacStopped`), device → Mac (`findMac`)

**Purpose:** Ring a lost device, or the Mac, at full volume.

```json
{"type": "findDevice", "data": {"action": "start"}}
{"type": "findDevice", "data": {"action": "stop"}}
{"type": "findMac", "data": {"action": "start"}}
{"type": "findMac", "data": {"action": "stop"}}
{"type": "findMacStopped", "data": {}}
```

The Mac sends `findDevice` only to devices that list `findDevice` in their handshake `capabilities`; such a device should ring even when silent and stop on `stop` or when the user dismisses it. On `findMac` with `start` the Mac unmutes, raises its volume to at least 75%, loops an alert sound and shows a Stop window; it stops on `stop`, on Stop, or after 60 seconds, and then restores the previous volume and mute state. Any connected device (primary or peer) may send `findMac`. When a ring ends, however it ended, the Mac sends `findMacStopped` to each device that asked for it, so the device can stop offering Stop; devices that don't know the message ignore it.

---

### 19b. Hotspot request (fork)

Mac → device: `{"type":"hotspotRequest","data":{"action":"on"|"off"}}`, sent only to a device whose handshake lists the `hotspotTrigger` capability, or over Bluetooth (section 22c). The device posts a notification whose text contains `airsynchotspot` (on) or `airsyncstophotspot` (off); a routine on the phone (Samsung Modes and Routines: "When a notification with this text appears") switches the hotspot. The app never changes the hotspot itself.

### 19c. Call alerts on a tablet (fork)

When the main device sends `call_event`, the Mac copies it unchanged to every clipboard peer whose handshake lists `callAlerts`. The peer may answer with `{"type":"callControlRequest","data":{"action":"accept"|"decline"|"end"}}`; the Mac passes the action to the main device as its usual `callControl`. Audio stays on the phone.

### 20. Mac Controls from the Main Device (fork)

**Direction:** device → Mac, as `remoteControl` actions (any connected device)

```json
{"type": "remoteControl", "data": {"action": "lock_screen"}}
{"type": "remoteControl", "data": {"action": "display_sleep"}}
{"type": "remoteControl", "data": {"action": "run_shortcut", "name": "Meeting Mode"}}
```

`lock_screen` already existed upstream. `display_sleep` runs `pmset displaysleepnow`. `run_shortcut` runs a macOS Shortcut only if the user ticked that exact name in Settings › Sync › Remote Controls; anything else is refused. The ticked names are sent to devices in `macInfo` as `"shortcuts": ["Meeting Mode", …]` so a device can offer them as buttons or a tile.

---

### 21. Reaching the Mac over a VPN (fork)

The sync server listens on every interface, so a device on the same VPN as the Mac (WireGuard, Tailscale or another tunnel) can reach it at the Mac's VPN address. The Mac lists those addresses in its QR code as one more parameter, after `key`:

```
airsync://192.168.1.20:6996?name=MacBook?plus=false?key=<key>?vpn=10.20.30.5,100.101.102.103
```

`vpn` holds up to 4 addresses found on tunnel interfaces (`utun`, `ipsec`, `ppp`, `wg`, `tun`, `tap`), and only private (RFC 1918), shared (100.64.0.0/10) or unique-local IPv6 (fc00::/7) ones: the Mac never offers a public address. Clients that don't know the parameter ignore it. A device should try the home-network addresses first and the VPN addresses after a short delay.

When the same device (same handshake `id`) handshakes again while its old session is still primary, the new session replaces it whatever address it used, because a device keeps one connection: leaving home, the Wi-Fi socket can still look open when the tunnel one arrives. Clients without an `id` keep upstream's rule, where only a local address may replace the primary.

The Mac shows how each device reached it (local Wi-Fi, VPN, USB cable or Bluetooth) from the handshake's `targetIpAddress`: `127.x` or `::1` is USB (`adb reverse`), one of the Mac's own tunnel addresses or 100.64.0.0/10 is VPN, anything else is the local network. A tunnel address counts as remote for the replace rule above even when it is in a private range such as 10.x. Nothing changes on the wire.

---

### 22. Bluetooth LE packets (fork)

The packet format is unchanged: `[index: UInt16 BE][total: UInt16 BE][payload]`. The fork adds limits both apps follow:

- A packet is at most one ATT payload: `maximumWriteValueLength(for: .withoutResponse)` on the Mac, negotiated MTU − 3 on the phone. The phone's packets used to be 3 bytes too long.
- A message is at most 64 KB; longer ones aren't sent.
- The Mac sends packets as writes without response, paced by CoreBluetooth's flow control, when the characteristic allows it. The phone sends one notification at a time across all characteristics.
- A receiver starts a message over at index 0 or when `total` changes, so a lost packet costs only that message.

### 22b. Bluetooth LE encryption (fork)

Upstream authenticated with a fixed token (the first 16 bytes of SHA-256 of the pairing key, base64) written in the clear, and sent every message in the clear. Anyone in range could read the clipboard and notifications, and replay the token to pose as the Mac. The fork replaces that with a handshake and per-connection encryption, using the 32-byte pairing key `K` from the QR code. There is no fallback: a side that gets anything else drops it, so both apps must be updated together.

Handshake, on the auth characteristics (Mac writes `a1520102`, phone notifies `a1520103`), each frame split into packets as in section 22 but not encrypted:

1. Mac → phone, hello: `A2 02 || Nm` (`Nm`: 32 random bytes).
2. Phone → Mac, proof: `B2 || Np || HMAC(Ka, "AirSync BLE v2 phone" || Nm || Np)` (`Np`: 32 random bytes).
3. Mac → phone, confirm: `A3 || HMAC(Ka, "AirSync BLE v2 mac" || Nm || Np)`.
4. Phone → Mac, result: `01` (ok) or `00` (failed).

`Ka = HKDF-SHA256(K, salt: none, info: "AirSync BLE v2 auth", 32 bytes)`. Each side checks the other's HMAC in constant time; a recorded proof is useless because the other side's random value differs next time. A new hello always starts over.

Session keys: `HKDF-SHA256(K, salt: Nm || Np, info: "AirSync BLE v2 session", 64 bytes)`; the first 32 bytes encrypt Mac → phone, the last 32 phone → Mac.

Every other message, on every characteristic, is sealed before it is split into packets: `counter (8 bytes BE) || AES-256-GCM ciphertext || tag (16)`, with nonce `00000000 || counter` and associated data `"AirSync BLE v2 m2p <uuid>"` or `"... p2m <uuid>"` (the characteristic's UUID in lower case). Counters start at 0 per direction and connection and must only go up; a receiver drops a frame whose counter isn't higher than the last one it accepted, or that fails to open. Messages are moved neither between directions nor between characteristics. Values that were single raw bytes (battery level, Mac battery, system state) are sealed messages too. The phone only takes writes from the Mac that finished the handshake.

The Wi-Fi WebSocket uses the same handshake with its own labels (section 22d).

### 22c. WebSocket messages over Bluetooth LE (fork)

Two more characteristics in the system service carry the same JSON messages as the WebSocket, sealed as in section 22b: `a1520109` (Mac writes) and `a152010a` (phone notifies). When there is no WebSocket session, each app sends a message there instead, if it is at most 32 KB and not one of the types that stay on Wi-Fi: the handshake (`device`, `macInfo`), `clipboardImage`, `appIcons`, `browseLs`/`browseData`, `mediaDragStart`, and pointer moves (`remoteControl` `mouse_move`, `mouse_click`, `mouse_scroll`). The receiver hands it to the same handlers as a WebSocket message from the main device. Phone-side notifications too large for this (with an icon) still go as title and text on the older notification characteristic. The Mac no longer writes the older layout, one characteristic per kind of message: it sent media and volume buttons there as well, so the phone could act on a button twice. It still reads what the phone notifies there (battery, large notifications, manual disconnect).

### 22d. Wi-Fi encryption (fork)

Upstream sealed every WebSocket message with the pairing key `K` itself and no counter. Nobody could read or change a message without `K`, but anyone who recorded one on the same network could send it again, in the same connection or a new one: repeat a lock or dial command, or replay a phone's `device` message and push the real phone off. The fork runs the handshake of section 22b on every WebSocket connection, with its own labels, so nothing recorded in one connection, or over Bluetooth, is of use in another.

Every frame is a WebSocket text frame holding base64. The server (the Mac) speaks first, as soon as the socket is open:

1. Mac → phone, hello: `A2 01 || Nm`.
2. Phone → Mac, proof: `B2 || Np || HMAC(Ka, "AirSync Wi-Fi v1 phone" || Nm || Np)`.
3. Mac → phone, confirm: `A3 || HMAC(Ka, "AirSync Wi-Fi v1 mac" || Nm || Np)`.
4. Phone → Mac, result: `01` (ok) or `00` (failed).

`Ka = HKDF-SHA256(K, salt: none, info: "AirSync Wi-Fi v1 auth", 32 bytes)`. Session keys: `HKDF-SHA256(K, salt: Nm || Np, info: "AirSync Wi-Fi v1 session", 64 bytes)`, first half Mac → phone. After step 4 every frame is `counter (8 bytes BE) || ciphertext || tag (16)` with nonce `00000000 || counter` and associated data `"AirSync Wi-Fi v1 m2p websocket"` or `"... p2m websocket"`, and the JSON messages flow as before (`device`, `macInfo`, …).

Counters start at 0 and go up by exactly one: a WebSocket doesn't lose messages, so a repeated, missing, altered or misdirected one ends the connection, and the phone reconnects with a new handshake. A connection counts as a session only after step 4. Until then it can't become the main device, isn't pinged and changes nothing when it closes; after 10 seconds it is ended.

There is no fallback, so **both apps need this version**. The pairing key is the same, so nobody has to pair again. When versions differ, the connection is refused with a WebSocket close code and a reason:

| Code | Meaning |
| --- | --- |
| 4003 | The device's app has no handshake: update it. An older phone app shows the reason, and the Mac shows a notification at most once an hour. |
| 4004 | Another pairing key: scan the QR code again. |
| 4005 | A message was altered, repeated or missing. |
| 4006 | The handshake didn't finish within 10 seconds. |

A newer phone app that meets an older Mac gets one of its messages instead of a hello, ends the connection and says to update the Mac.

Not covered: there is no forward secrecy. Someone who recorded traffic and later gets the pairing key could read it, as before. Resetting the key on the Mac ends every connection and needs a new pairing.

### 22e. Waking a phone (fork)

The wake-up request goes to the phone's HTTP port 8888 (`POST /wakeup`), or by UDP to port 8889 when that fails, before any connection exists. Upstream sent it in the clear, so anyone on the network could send one. Here it is sealed:

```json
{"type": "wakeUpRequest", "sealed": "<base64>"}
```

The base64 holds a random 12-byte nonce, then AES-256-GCM (with its 16-byte tag at the end) over the time it was sent (milliseconds since 1970, 8 bytes, big-endian) followed by `{"macIP": …, "macPort": …, "macName": …}`. The key is `HKDF-SHA256(K, salt: none, info: "AirSync wake-up v1", 32 bytes)`, and the associated data is that same text.

The phone tries the pairing keys it holds; the one that opens the request says which Mac sent it. It ignores a request that no key opens, one sent more than 5 minutes before or after its own clock, one it has seen before, and one whose address isn't on a private network. After that it connects as usual, and the handshake of section 22d proves the Mac again. An older phone app ignores a sealed request, and a phone with this version ignores a plain one.

---

## File Transfer Protocol

File transfers in AirSync are implemented with reliability mechanisms including chunked transmission, checksums, and sliding window acknowledgments.

### Features

- Bidirectional transfer (Mac to Android and Android to Mac)
- Chunked transmission (64 KB chunks)
- SHA256 checksum verification
- Sliding window acknowledgment (8 chunks maximum in-flight)
- Automatic retry (3 attempts per chunk)
- Base64 encoding for JSON transport

### File Transfer Init

Initiates a file transfer session with file metadata and checksum.

```json
{
  "type": "fileTransferInit",
  "data": {
    "id": "transfer_uuid_abc123",
    "name": "document.pdf",
    "size": 2097152,
    "mime": "application/pdf",
    "checksum": "a1b2c3d4e5f6..."
  }
}
```

Fields:

- `id` - Unique transfer identifier (UUID)
- `name` - Original filename
- `size` - Total file size in bytes
- `mime` - MIME type (optional)
- `checksum` - SHA256 hexadecimal hash (optional but recommended)

### File Chunk

Sends a chunk of file data during transfer.

```json
{
  "type": "fileChunk",
  "data": {
    "id": "transfer_uuid_abc123",
    "index": 0,
    "chunk": "SGVsbG8gV29ybGQhIFRoaXMgaXMgYSB0ZXN0IGZpbGUgY29udGVudC4="
  }
}
```

Fields:

- `id` - Matches the fileTransferInit `id`
- `index` - Chunk sequence number (0-based)
- `chunk` - Base64-encoded file data

Default chunk size is 64 KB. The sender maintains a sliding window allowing up to 8 chunks to be in-flight before waiting for acknowledgments.

### File Chunk Acknowledgment

Receiver acknowledges successful receipt and processing of a chunk.

```json
{
  "type": "fileChunkAck",
  "data": {
    "id": "transfer_uuid_abc123",
    "index": 0
  }
}
```

The sender processes acknowledgments to implement sliding window flow control:

1. Sender transmits chunks 0-7 (window size = 8)
2. Receiver processes and acknowledges chunk 0
3. Sender immediately transmits chunk 8
4. Receiver continues processing and acknowledging chunks
5. Sender maintains the sliding window throughout transfer

### File Transfer Complete

Signals completion of file transmission.

```json
{
  "type": "fileTransferComplete",
  "data": {
    "id": "transfer_uuid_abc123",
    "name": "document.pdf",
    "size": 2097152,
    "checksum": "a1b2c3d4e5f6..."
  }
}
```

### Transfer Verified

Receiver confirms file integrity by verifying checksum match.

```json
{
  "type": "transferVerified",
  "data": {
    "id": "transfer_uuid_abc123",
    "verified": true
  }
}
```

If checksum verification fails:

```json
{
  "type": "transferVerified",
  "data": {
    "id": "transfer_uuid_abc123",
    "verified": false
  }
}
```

### Complete Transfer Sequence

```
1. Sender → Receiver: fileTransferInit
   id: abc123, name: photo.jpg, size: 1048576, checksum: 5f83...

2. Sender → Receiver: fileChunk (index 0-7)
3. Receiver → Sender: fileChunkAck (index 0)
4. Sender → Receiver: fileChunk (index 8)
   ... continue with sliding window ...

N. Sender → Receiver: fileTransferComplete
   checksum: 5f83...

N+1. Receiver → Sender: transferVerified (verified: true)
```

### Checksum Calculation

```python
import hashlib

def calculate_checksum(file_path):
    sha256_hash = hashlib.sha256()
    with open(file_path, "rb") as f:
        for chunk in iter(lambda: f.read(4096), b""):
            sha256_hash.update(chunk)
    return sha256_hash.hexdigest()
```

---

## Implementation Examples

### Python Client

```python
import json
import websocket
import threading
import base64
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
import os

class AirSyncClient:
    def __init__(self, host, port, encryption_key=None):
        self.host = host
        self.port = port
        self.key = base64.b64decode(encryption_key) if encryption_key else None
        self.ws = None
        self.connected = False

    def connect(self):
        url = f"ws://{self.host}:{self.port}/socket"
        self.ws = websocket.WebSocketApp(
            url,
            on_message=self.on_message,
            on_error=self.on_error,
            on_close=self.on_close,
            on_open=self.on_open
        )
        self.wst = threading.Thread(target=self.ws.run_forever)
        self.wst.daemon = True
        self.wst.start()

    def on_open(self, ws):
        self.connected = True
        print("Connected to AirSync server")
        self.send_device_message()

    def on_message(self, ws, message):
        msg_dict = self.decrypt_and_decode(message)
        if msg_dict['type'] == 'macInfo':
            print(f"Connected to {msg_dict['data']['name']}")

    def on_error(self, ws, error):
        print(f"Error: {error}")

    def on_close(self, ws, close_status_code, close_msg):
        self.connected = False
        print("Disconnected from AirSync server")

    def send_device_message(self):
        device_msg = {
            "type": "device",
            "data": {
                "name": "My Android Device",
                "ipAddress": "192.168.1.100",
                "port": 8090,
                "version": "2.0.0"
            }
        }
        self.send_message(device_msg)

    def send_message(self, msg_dict):
        json_str = json.dumps(msg_dict)
        if self.key:
            encrypted = self.encrypt_message(json_str)
        else:
            encrypted = json_str
        self.ws.send(encrypted)

    def encrypt_message(self, message):
        nonce = os.urandom(12)
        cipher = AESGCM(self.key)
        ciphertext = cipher.encrypt(nonce, message.encode(), None)
        combined = nonce + ciphertext
        return base64.b64encode(combined).decode()

    def decrypt_and_decode(self, message):
        if self.key:
            try:
                combined = base64.b64decode(message)
                nonce = combined[:12]
                ciphertext = combined[12:]
                cipher = AESGCM(self.key)
                plaintext = cipher.decrypt(nonce, ciphertext, None)
                return json.loads(plaintext.decode())
            except:
                return json.loads(message)
        else:
            return json.loads(message)

    def send_media_control(self, action):
        msg = {
            "type": "mediaControl",
            "data": {"action": action}
        }
        self.send_message(msg)

# Usage
client = AirSyncClient("192.168.1.50", 5297)
client.connect()
client.send_media_control("play")
```

### JavaScript/Node.js Client

```javascript
const WebSocket = require("ws");
const crypto = require("crypto");

class AirSyncClient {
  constructor(host, port, encryptionKey = null) {
    this.host = host;
    this.port = port;
    this.key = encryptionKey ? Buffer.from(encryptionKey, "base64") : null;
    this.ws = null;
    this.connected = false;
  }

  connect() {
    const url = `ws://${this.host}:${this.port}/socket`;
    this.ws = new WebSocket(url);

    this.ws.on("open", () => this.onOpen());
    this.ws.on("message", (msg) => this.onMessage(msg));
    this.ws.on("error", (error) => this.onError(error));
    this.ws.on("close", () => this.onClose());
  }

  onOpen() {
    this.connected = true;
    console.log("Connected to AirSync server");
    this.sendDeviceMessage();
  }

  onMessage(rawMessage) {
    const msgDict = this.decryptAndDecode(rawMessage);
    if (msgDict.type === "macInfo") {
      console.log(`Connected to ${msgDict.data.name}`);
    }
  }

  onError(error) {
    console.error("Error:", error);
  }

  onClose() {
    this.connected = false;
    console.log("Disconnected from AirSync server");
  }

  sendDeviceMessage() {
    const deviceMsg = {
      type: "device",
      data: {
        name: "My Android Device",
        ipAddress: "192.168.1.100",
        port: 8090,
        version: "2.0.0",
      },
    };
    this.sendMessage(deviceMsg);
  }

  sendMessage(msgDict) {
    const jsonStr = JSON.stringify(msgDict);
    const toSend = this.key ? this.encryptMessage(jsonStr) : jsonStr;
    this.ws.send(toSend);
  }

  encryptMessage(message) {
    const nonce = crypto.randomBytes(12);
    const cipher = crypto.createCipheriv("aes-256-gcm", this.key, nonce);

    let encrypted = cipher.update(message, "utf8", "binary");
    encrypted += cipher.final("binary");

    const tag = cipher.getAuthTag();
    const combined = Buffer.concat([
      nonce,
      Buffer.from(encrypted, "binary"),
      tag,
    ]);

    return combined.toString("base64");
  }

  decryptAndDecode(rawMessage) {
    if (this.key) {
      try {
        const combined = Buffer.from(rawMessage, "base64");
        const nonce = combined.slice(0, 12);
        const ciphertext = combined.slice(12, -16);
        const tag = combined.slice(-16);

        const decipher = crypto.createDecipheriv(
          "aes-256-gcm",
          this.key,
          nonce
        );
        decipher.setAuthTag(tag);

        let decrypted = decipher.update(ciphertext, "binary", "utf8");
        decrypted += decipher.final("utf8");

        return JSON.parse(decrypted);
      } catch (e) {
        return JSON.parse(rawMessage);
      }
    } else {
      return JSON.parse(rawMessage);
    }
  }

  sendMediaControl(action) {
    const msg = {
      type: "mediaControl",
      data: { action },
    };
    this.sendMessage(msg);
  }
}

// Usage
const client = new AirSyncClient("192.168.1.50", 5297);
client.connect();
client.sendMediaControl("play");
```

---

## Implementation Guide

### Requirements Checklist

- [ ] WebSocket server listening on port 5297 (configurable)
- [ ] Message encryption using AES-256-GCM
- [ ] JSON message parsing and validation
- [ ] Session management (multiple concurrent clients)
- [ ] Message routing to active sessions
- [ ] File transfer with chunk acknowledgment
- [ ] Checksum verification (SHA256)
- [ ] Graceful connection handling

### Recommended Libraries

**Python:**

```bash
pip install websocket-server cryptography
```

**Node.js:**

```bash
npm install ws crypto
```

**Go:**

```bash
go get github.com/gorilla/websocket
go get github.com/awnumar/memguard
```

**Rust:**

```toml
[dependencies]
tokio = { version = "1", features = ["full"] }
tokio-tungstenite = "0.20"
aes-gcm = "0.10"
```

### Connection Lifecycle

```
1. Start WebSocket server on Mac and generate QR code for pairing
2. Android device scans QR code and initiates connection with device info message
3. Mac receives device message and sends back macInfo message
4. Android compares app list from macInfo response and sends appIcons message if there are mismatches
5. Start regular listeners and polling for:
   - Notifications from Android
   - Media info updates from Android
   - Device status (battery, music, etc.) from Android
   - Device info updates from Android
   - Bidirectional clipboard and other service messages
6. Handle on-demand messages for features such as:
   - Clipboard synchronization
   - File transfer
   - Media control
   - Volume control
   - And other feature-specific commands
7. Disconnect request can be made from Mac to Android
8. Optional: Use reconnect feature to send reconnection message to Android if it can receive it,
   initiate device info message remotely, and repeat the flow from step 3
9. Connection closed (explicit or network error)
10. Cleanup: remove session, free resources
```

### Error Handling

Connection Errors:

- Invalid host/port: Connection refused
- Network unreachable: Socket error
- Timeout: Close after 30 seconds inactivity

Message Errors:

- Invalid JSON: Log and ignore (don't disconnect)
- Unknown message type: Log warning
- Decryption failure: Log error and close connection
- Missing required fields: Validate and reject

File Transfer Errors:

- Checksum mismatch: Notify user and request retry
- Chunk timeout: Retry up to 3 times
- Transfer size exceeded: Reject and close

### Testing Implementation

Manual WebSocket Test:

```bash
npm install -g wscat
wscat -c ws://192.168.1.50:5297/socket

# Send device message
{
  "type": "device",
  "data": {
    "name": "Test Device",
    "ipAddress": "192.168.1.100",
    "port": 8090,
    "version": "2.0.0"
  }
}
```

Automated Test Suite:

- Test each message type
- Test encryption/decryption roundtrip
- Test file transfer with various sizes
- Test concurrent connections
- Test error conditions

Integration Testing:

- Connect real Android device
- Verify all message types received correctly
- Verify all commands executed on Android
- Test with network interruptions
- Monitor for memory leaks in long-running tests

---

## Quick Reference

### Default Configuration

```
Port:           5297
Encryption:     AES-256-GCM
Message Format: JSON
Endpoint:       /socket
Chunk Size:     64 KB
Window Size:    8 chunks
Max Retries:    3
Timeout:        30 seconds
```

### Common Workflows

**Control Music Playback:**

```json
{"type": "mediaControl", "data": {"action": "play"}}
{"type": "mediaControl", "data": {"action": "next"}}
{"type": "mediaControl", "data": {"action": "volumeUp"}}
```

**Send File Transfer:**

```json
{"type": "fileTransferInit", "data": {"id": "uuid", "name": "file.pdf", "size": 1024000, "checksum": "sha256hex"}}
{"type": "fileChunk", "data": {"id": "uuid", "index": 0, "chunk": "base64data"}}
{"type": "fileChunkAck", "data": {"id": "uuid", "index": 0}}
{"type": "fileTransferComplete", "data": {"id": "uuid", "name": "file.pdf", "size": 1024000, "checksum": "sha256hex"}}
{"type": "transferVerified", "data": {"id": "uuid", "verified": true}}
```

**Sync Notifications:**

```json
{"type": "notification", "data": {"id": "n_123", "title": "Message", "body": "Content", "app": "WhatsApp"}}
{"type": "notificationAction", "data": {"id": "n_123", "name": "reply", "text": "Reply text"}}
{"type": "notificationActionResponse", "data": {"id": "n_123", "action": "reply", "success": true}}
```

---

**Document Version:** 2.1.3
**Last Updated:** October 23, 2025
**Protocol Status:** Stable

## 23. Walk-away lock (fork)

Off by default (Settings › My Mac › Nearby). When on, the Mac reads the Bluetooth signal strength of the authenticated phone every 3 seconds. `WalkAwayDetector` (Core/FeatureLogic, tested) keeps the last 10 seconds of readings and treats the phone as away when their median is below the chosen distance (near −65 dBm, room −75, far −85) or when there has been no reading for 10 seconds. It locks after 20 seconds away, once per walk-away, and only after it has seen the phone near while the Mac was unlocked. It never unlocks the Mac. Readings come only from the authenticated phone, so a stranger's device can't affect it. If Bluetooth drops for another reason (phone Bluetooth off), the Mac locks too; that's the safe side.

## 24. Recent phone photos (fork)

A device that declares `recentPhotos` lists its newest photos; the menu bar shows them as thumbnails (Recent Photos, collapsed until opened). Dragging one out asks the phone for the full photo, which is saved to a private temporary folder (0700) only for that drop and cleared on refresh and quit. Messages: `recentPhotosRequest {limit}`, `recentPhotos {photos:[{id,name,takenAt,thumbnail}]}`, `photoRequest {id}`, `photoData {id,name,mime,image}` or `{id,error}`. The Mac accepts at most 30 thumbnails of 96 KB, photos of 5 MB (the phone shrinks larger ones to JPEG), ids of digits only, names stripped of folders, and only JPEG or PNG data that matches its declared type; photos it didn't ask for are dropped. Wi-Fi only: these are never sent or accepted over Bluetooth. Only the main device's photos are shown.

## 25. Focus sync (fork)

macOS gives apps no public way to read or set Focus without extra entitlements, so:

- Phone → Mac: a device that declares `focusSync` sends `{"type":"focusState","data":{"on":true}}` when its Do Not Disturb changes (Wi-Fi or Bluetooth). With "Follow my phone's Do Not Disturb" on (off by default), the Mac runs the user's shortcut "AirSync Focus On" or "AirSync Focus Off" through `/usr/bin/shortcuts run`. Only those two fixed names are run.
- Mac → phone: the Shortcuts action "Set Phone Do Not Disturb" sends `{"type":"focusRequest","data":{"action":"on"|"off"}}`. The phone sets Do Not Disturb through its notification listener (Priority only for on, all notifications for off). Automatic Mac → phone needs a Shortcuts automation that runs when a Focus changes, where macOS offers that trigger.
- Echoes: the Mac ignores the phone's report of a state it asked for in the last 15 seconds; the phone ignores a request for the state it's already in.

## 26. Bluetooth standby and switching networks (fork)

**Why.** Upstream drops Bluetooth five seconds after Wi-Fi is stable and only starts looking for the
phone over Bluetooth about 25 seconds after Wi-Fi goes away (20 s session timeout plus a 5 s wait).
Every failover then needs a scan, a connection and a handshake, so it is slow and often fails.

**Standby link.** The Mac now keeps the Bluetooth link to the main phone while Wi-Fi works, and looks
for the phone over Bluetooth when Wi-Fi connects without one. The phone keeps advertising while its
socket is open (it stops only while a Mac is connected over Bluetooth) and sends its Bluetooth
battery heartbeat every 30 s instead of 5 s while the socket is open, which stays inside the Mac's
120 s Bluetooth watchdog. When the Wi-Fi session ends, the Mac moves to the Bluetooth link straight
away. When the phone's first message arrives over Bluetooth while the Mac still holds a Wi-Fi
session that has been quiet for 6 s, the Mac ends that session through the usual stale-session path
instead of waiting for the 20 s timeout (the phone uses Bluetooth only once its socket is down).

**Only the main phone (`bleIdentity`).** Every paired device has the Bluetooth key (the Pad shares
the pairing), so a passed handshake doesn't say which device it is. After the handshake the phone
sends, over the sealed message channel:

```json
{"type":"bleIdentity","data":{"id":"<the id from its Wi-Fi handshake>"}}
```

The Mac remembers the main device's id from the Wi-Fi handshake (`bleMainDeviceID`). Until a
matching id arrives the link stays at `connected` and nothing it sends is used (battery, legacy
characteristics and tunnelled messages are all ignored). A different id, a missing id, or no id
within 10 s disconnects it and skips that peripheral for 10 minutes; this does not count as the
user's own disconnect, so auto-connect keeps looking. With no main device known yet (never paired
over Wi-Fi) the Mac accepts the device as before. The watchdog's disconnect is no longer treated as
a manual one either. Older phones that don't send `bleIdentity` are dropped once the Mac knows a
main device, so both apps update together.

**Phone hotspot.** The phone's UDP presence message had no port, so the Mac stored port 0 and the
reachability check before switching from Bluetooth to Wi-Fi always failed where Bonjour doesn't
reach, such as when the Mac joins the phone's own hotspot. The Mac now uses the phone's wake-up port
(8888, the same one its Bonjour record names) when the message has none, and the phone now sends
`"port": 8888`. A wake-up request that arrives while the phone is in the middle of an automatic
reconnect attempt (to the Mac's old address) now waits for that attempt to finish and then connects
to the address in the request, instead of being dropped.

Code: `Core/FeatureLogic/BLEStandbyPolicy.swift` (tested), `BLECentralManager`, `AppState`,
`DiscoveryManager`, `UdpBroadcastDiscovery`, `WebSocketServer+Bluetooth/+Ping/+Handlers`.

**After sleep (fork).** A Bluetooth link from before sleep often dies while the Mac sleeps, and macOS can be slow to report it, so the Mac kept showing the phone as connected, refused a manual connect and didn't scan. On wake, `BLECentralManager.checkLinkAfterWake()` runs the normal disconnect cleanup at once when the peripheral is no longer connected, and otherwise gives the link `wakeCheckSeconds` (40 s) to be heard from (the phone's heartbeat comes every 5 s without Wi-Fi, 30 s with it) and reads its signal strength; a failed read drops it. The Wi-Fi server checks its sessions from before sleep three seconds after wake instead of waiting for the next ping.

**Takeover without Wi-Fi (fork).** Three things kept Bluetooth from taking over when Wi-Fi went away. (1) A server restart dropped the Wi-Fi session without the disconnect callback, so the app kept showing the device ("Looking for…") with nothing behind it: `stop()` now clears a device shown over Wi-Fi, and a 10 s check clears one that has had no Wi-Fi session for two checks. (2) A tablet passes the handshake (every paired device shares the key) but isn't the main phone, and it changes its Bluetooth address, so the Mac's skip list didn't hold and each round kept the Mac from finding the phone: tablets no longer offer Bluetooth at all (Android), and the Mac sends any other non-main device a sealed `bleNotMain`, which ends the link on both sides. (3) Only a device that lists `calls` (or lists no capabilities, like a stock app) becomes the Bluetooth main device, so a tablet that was main for a while can't lock the phone out.

## 27. Sending files over the AirSync connection (fork)

**Why.** Sending from the Mac to the phone uses Quick Share, which finds the phone over Bonjour.
When the Mac is on the phone's own hotspot the phone doesn't announce Quick Share there
(`dns-sd -B _FC9F5ED42C8A._tcp` lists only the Mac's own entry), so the send waits forever.

**What.** When the phone is connected over Wi-Fi and declares `directFiles`, the Quick Share window
offers "Send over AirSync" while it looks for the phone, and switches to it by itself after 8 s
if Quick Share still hasn't found the phone. Files go over AirSync's own encrypted WebSocket and
land in the phone's Downloads/AirSync, with a notification. Never over Bluetooth.

**Protocol.** One file at a time; ids are UUIDs.

| Message | From | Data |
| --- | --- | --- |
| `fileOffer` | Mac | `id`, `name` (no folders), `size` (≤ 1 GB), `mime`, `chunks` |
| `fileChunk` | Mac | `id`, `index` (from 0, in order), `data` (base64, ≤ 192 KB raw) |
| `fileDone` | Mac | `id`, `sha256` (lowercase hex of the whole file) |
| `fileCancel` | Mac | `id` |
| `fileReply` | phone | `id`, `status` (`ready`, `ack` with `index`, `saved`, `failed` with `reason`) |

The Mac keeps at most 4 chunks unacknowledged and gives up after 20 s without a reply. The phone
writes to its cache, refuses chunks out of order or past the offered size, checks the size and
SHA-256 on `fileDone`, and only then copies the file to Downloads/AirSync. Anything else is
deleted. A new offer discards any half-received file.

Code: `Core/Peers/DirectFiles.swift` (tested), `Core/Util/DirectFileSender.swift`,
`QuickShareManager.handOffToAirSync()`, `QuickShareTransferSheet`. Android:
`fork/core/files/DirectFilesProtocol.kt` (tested), `fork/files/DirectFileReceiver.kt`.

## 28. Accepting the Mac's Quick Share transfers by pairing code (fork)

**Why.** The phone already skips its Accept prompt for files from the paired Mac, but only when the
sender's address matches AirSync's own Wi-Fi connection to the Mac. On Bluetooth, or when that
address isn't known, the phone asked every time.

**What.** As soon as an outgoing Quick Share connection is set up, the Mac sends its pairing code
(the PIN it shows) to its connected devices over AirSync's encrypted connection, or over the
encrypted Bluetooth link when no Wi-Fi session took it:

```json
{"type":"quickSharePin","data":{"pin":"0427"}}
```

The receiving phone computes the same code from its own Quick Share handshake. When the sender uses
the paired Mac's name and its code matches one announced in the last 60 s, the transfer is accepted
without a prompt; each code accepts one transfer. The phone waits up to 3 s for the code, because it
can arrive just after the transfer's introduction. Devices declare `quickSharePin`. Someone nearby
who copies the Mac's name would also need their own handshake to produce the Mac's code in that
minute, which a 4-digit code makes a 1 in 10,000 chance per announced transfer.

Code: `MacToDeviceCommand.quickSharePin`, `Core/Util/QuickSharePinAnnouncer.swift`,
`QuickShareManager.connectionWasEstablished`. Android: `fork/core/quickshare/QuickSharePins.kt`
(tested), `fork/quickshare/QuickSharePinHandler.kt`, `QuickShareService`.

## 29. Compact menu bar item by default (fork)

On a MacBook with a notch, macOS moves a menu bar item that doesn't fit right of the notch to the
left of it. Upstream's defaults (the device's name, then unread count plus recent app icons) made
the AirSync item wide. The fork's defaults are now: device name off, notifications as the unread
count only. Music text was already off by default. Only defaults change: anything already chosen in
Settings › Menu Bar is kept, so a Mac that saved the old values keeps them until changed there.

**Handover fixes (Dec 27).** When the Wi-Fi session timed out, `AppState.disconnectDevice(manual:
false)` still called `BLECentralManager.disconnect()`, which dropped the standby link right after
the Mac switched to it and marked Bluetooth as manually disconnected, so auto-connect stopped until
the user connected by hand. Now only a user's disconnect ends Bluetooth. macOS can also keep the
radio link up after the app lets go, so the phone never heard the Mac leave and kept showing
"connected": before letting go of an authenticated link, the Mac sends a sealed
`{"type":"bleGoodbye","data":{}}` and releases the connection 0.3 s later; the phone ends its
session, releases the link and advertises again.

## 31. Phone hotspot switch and fast join (fork)

**What.** The menu bar's hotspot row shows a real switch once the phone reports whether its hotspot is on, and the Mac joins the hotspot as soon as it starts instead of waiting for macOS auto-join.

**Phone → Mac.** `{"type":"hotspotState","data":{"on":true,"addresses":["10.1.2.1"]}}`, sent on each change, when a Mac connects over Wi-Fi (after `macInfo`) and over Bluetooth (after the identity). The phone reads the system's sticky hotspot broadcast; it never switches the hotspot itself, which stays with the routine behind `hotspotRequest`. `addresses` are the phone's IPv4 addresses on the hotspot interface (at most four). Capability `hotspotState`. Accepted over Bluetooth.

**Switch.** Without a report (older phone app) the row keeps its Turn On and Turn Off buttons. With one, it shows a switch; while waiting for the phone after a press it shows "Turning on"/"Turning off" for up to 25 s.

**Joining.** `PhoneHotspot.shouldJoin` joins when the hotspot is on, the Mac isn't on it already (one of its IPv4 addresses shares a /24 with the phone's hotspot address, which needs no Location permission), a hotspot name is set in Settings, and either the Mac asked for the hotspot in the last 120 s or "Join my phone's hotspot right away" is on and the Mac's Wi-Fi isn't joined to anything. `HotspotJoiner` runs `/usr/sbin/networksetup -setairportnetwork <interface> <name>` with no password (no shell; the name is a separate argument), so macOS uses the password it saved when the user joined the hotspot once. AirSync stores no password. It retries every 3 s, up to 10 times, while the hotspot isn't visible yet, and stops when macOS refuses.

## 32. Track position on the phone (fork)

media-control reports a track's elapsed time with the moment it measured it, which can be minutes old. The Mac now sends the position as of sending (`PlaybackClock`), stamped with the send time, and adds `sentAt`, its own clock in milliseconds. A fork phone moves the timestamp onto its own clock (receive time minus `sentAt` plus the timestamp), so a phone clock that runs ahead or behind no longer shifts the bar; an older phone reads `elapsedTime` and `timestamp` as before. The seek check that decides when to resend compares where the track is now. On the phone, the in-app player counts from the report time like the notification, the notification's own play and pause start from where its bar is, and a player that reports a rate of 0 while playing counts at normal speed.

## 33. Call audio on the Mac (fork)

The Mac can carry a phone call's audio. It starts when you answer on the Mac, or with **Talk on
this Mac** in the call window or menu bar. The phone needs Android 13 or later and Shizuku.

- **Request:** `callAudioStart {port, key}` goes to the main phone over its Wi-Fi session only.
  `callAudioStop` ends it. The phone answers `callAudioState {on, reason}`.
- **Stream:** the phone connects to the Mac's port. Each packet is `[u16 length][AES-256-GCM
  ciphertext and tag]`, with a new 256-bit key per stream and a nonce of direction and counter.
  The phone's first packet is `AirSync call 1`; the microphone opens only after it verifies.
- **Audio:** 16 kHz mono 16-bit, 20 ms frames. Each side keeps at most 200 ms buffered.
- **Phone:** a Shizuku user service captures `VOICE_DOWNLINK` and plays the Mac's voice as
  in-call music (a media track on the telephony output). The app does the network and encryption.
- **Dialling:** `callDial {number}` asks the phone to call, digits with an optional `+` only.
  The phone answers `callDialResult {ok, reason}`.
- **Limits:** not over Bluetooth alone. While the Mac's audio is arriving, the phone silences its call speaker and
  microphone. `callAudioState` carries `phoneMicOn` until the phone reads its microphone as muted, and
  the Mac says the microphone is still on.

## 34. Muting notifications on the Mac (fork)

**Mute notifications on this Mac** (Settings › Notifications & Alerts, or the bell button on the
home screen and in the menu bar; one setting) stops AirSync's macOS banners and sounds, including
its own alerts and call banners. The call pop-up and its ring have their own settings. Phone
notifications still arrive and stay in AirSync's notification list.

AirSync removes a listed notification, and with "Sync notification dismissals" on dismisses it on
the phone, only when the user dismissed it in macOS: AirSync posted it, macOS showed it, and it is
gone now (`FeatureLogic/SystemNotificationTracker.swift`). Upstream removed every listed
notification that macOS didn't show, so muted ones, apps set to Silent on the Mac, codes and
private apps set to Don't show, and banners cleared by turning Mute on vanished within 15 s and
could be dismissed on the phone.

## 35. File Access in the Finder (fork)

With File Access on, the phone runs a small read-only WebDAV server on port 9081 and the Mac mounts it in the Finder. Upstream's server had no login: anyone on the same network could list and download the phone's shared storage, and a path with `..` also reached the app's own private files, the pairing key among them. (Upstream later limited it to the Mac's address.)

The phone now makes a new 256-bit secret for every Wi-Fi connection and sends it inside the sealed `device` handshake: `"fileAccess":{"port":9081,"secret":"<64 hex digits>"}`. Every path must start with it, `/<secret>/DCIM/…`; anything else gets 404, for every method. Without a connected Mac there is no secret, so nothing is served. A path that leads out of the shared storage also gets 404. The Mac mounts `http://<phone>:9081/<secret>/` and mounts again when a reconnect brings a new secret. Neither app logs the secret.

Not covered: the file transfer itself is plain HTTP, because the Finder's WebDAV client can't be told to trust a certificate the phone made. Someone who can record the traffic between the two devices sees the files being opened, and the secret until the phone reconnects. On a network you don't trust, turn File Access off; sending files over the AirSync connection (section 27) is sealed.
