//
//  HandshakeResolver.swift
//  airsync-mac
//
//  Decides what a handshaking session becomes. Pure logic, no side effects.
//

import Foundation

enum HandshakeOutcome: Equatable {
    /// The session becomes the primary device (there was none, or it is the primary already).
    case primary
    /// The primary device reconnected over a local address: the new session replaces `previous`.
    case replacePrimary(previous: SessionID)
    /// A different device: it joins as a clipboard peer and the primary is left alone.
    case peer
    /// A second, non-local session of the primary device (for example over a VPN while it is
    /// also on Wi-Fi). Ignored so the local session stays primary, as upstream does.
    case ignore
}

enum HandshakeResolver {
    /// - Parameters:
    ///   - session: the session that sent the handshake.
    ///   - device: what it says about itself.
    ///   - isLocalAddress: whether it reached the Mac on a private-network address.
    ///   - currentPrimary: the primary session, if any.
    ///   - primaryDevice: the primary's device, if the primary has finished its own handshake.
    static func resolve(
        session: SessionID,
        device: DeviceDescriptor,
        isLocalAddress: Bool,
        currentPrimary: SessionID?,
        primaryDevice: DeviceDescriptor?
    ) -> HandshakeOutcome {
        guard let currentPrimary, currentPrimary != session else { return .primary }

        // The primary socket is open but has not said who it is yet. Whoever completes a
        // handshake first becomes primary; the other session joins as a peer when its own
        // handshake arrives. Nothing is closed.
        guard let primaryDevice else { return .primary }

        if isDifferentDevice(device, primaryDevice) {
            return .peer
        }
        return isLocalAddress ? .replacePrimary(previous: currentPrimary) : .ignore
    }

    /// Two handshakes come from different devices only when both carry an id and the ids differ.
    /// Old clients send no id; they are treated as the same device, which keeps upstream's
    /// single-device behaviour for them.
    static func isDifferentDevice(_ lhs: DeviceDescriptor, _ rhs: DeviceDescriptor) -> Bool {
        !lhs.deviceId.isEmpty && !rhs.deviceId.isEmpty && lhs.deviceId != rhs.deviceId
    }
}
