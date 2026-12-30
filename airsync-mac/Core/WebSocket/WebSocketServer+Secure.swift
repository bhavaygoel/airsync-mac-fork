//
//  WebSocketServer+Secure.swift
//  airsync-mac
//
//  Fork: the secure handshake of every WebSocket connection (DOCUMENTATION.md section 22d).
//  A socket is only a socket until the device behind it has proven it holds the pairing key:
//  until then it is no session, can't become the main device and can't disturb the one there is.
//

import Foundation
import Swifter

extension WebSocketServer {
    /// How long a new connection may take to finish the handshake (the phone allows as much).
    private static let handshakeTimeout: TimeInterval = 10
    /// Lets the close frame go out before the socket is cut.
    private static let closeGrace: TimeInterval = 1

    // MARK: - Socket events

    /// A socket opened: the Mac speaks first.
    func socketOpened(_ session: WebSocketSession) {
        let id = ObjectIdentifier(session)
        lock.lock()
        openSockets.insert(id)
        guard let key = symmetricKey else {
            lock.unlock()
            print("[websocket] Refused a connection: no pairing key")
            hangUp(session)
            return
        }
        var link = WiFiSecureLink()
        session.writeText(link.begin(sharedKey: key))
        secureLinks[id] = link
        lock.unlock()

        // On the main queue: Swifter's readers can use up the global queues' threads.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.handshakeTimeout) { [weak self, weak session] in
            guard let self, let session else { return }
            self.lock.lock()
            let unfinished = self.secureLinks[id]?.isSecured == false
            self.lock.unlock()
            if unfinished { self.refuse(session, .handshakeTimeout) }
        }
    }

    /// Returns the opened message, or nil when the frame belonged to the handshake or was refused.
    func openFrame(_ text: String, from session: WebSocketSession) -> Data? {
        let id = ObjectIdentifier(session)
        lock.lock()
        // Nothing is read from a connection that was refused or ended; it has to go.
        guard let event = secureLinks[id]?.receive(text) else {
            lock.unlock()
            hangUp(session)
            return nil
        }
        if case .reply(let frame) = event { session.writeText(frame) }
        lock.unlock()

        switch event {
        case .reply:
            return nil
        case .secured:
            sessionSecured(session)
            return nil
        case .message(let message):
            return message
        case .refused(let refusal):
            refuse(session, refusal)
            return nil
        }
    }

    /// Seals `data` and writes it. The counter and the order on the wire must match, so callers
    /// hold `lock` around the whole call.
    func writeSealed(_ data: Data, to session: WebSocketSession) {
        guard let sealed = secureLinks[ObjectIdentifier(session)]?.seal(data) else {
            print("[websocket] Not sent: the connection isn't secured")
            return
        }
        session.writeText(sealed)
    }

    // MARK: - Ending a connection

    private func refuse(_ session: WebSocketSession, _ refusal: WiFiSecureLink.Refusal) {
        guard end(session, closePayload: refusal.closePayload) else { return }
        ForkLog.link("Ended a Wi-Fi connection: \(refusal.reason)")
        if refusal == .outdatedApp { OutdatedAppNotice.report() }
    }

    /// Ends a connection for good: nothing more is read from it or sent to it. Returns false when
    /// it had already ended.
    @discardableResult
    func end(_ session: WebSocketSession, closePayload: [UInt8] = []) -> Bool {
        lock.lock()
        let wasOpen = secureLinks.removeValue(forKey: ObjectIdentifier(session)) != nil
        if wasOpen { session.writeFrame(ArraySlice(closePayload), .close) }
        lock.unlock()
        guard wasOpen else { return false }
        // An app that doesn't answer the close frame would keep the socket open.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeGrace) { [weak self, weak session] in
            guard let self, let session else { return }
            self.hangUp(session)
        }
        return true
    }

    func endAllConnections() {
        lock.lock()
        let sessions = activeSessions
        lock.unlock()
        sessions.forEach { end($0) }
    }

    /// Stops the traffic on a socket. Swifter's reader then sees the end and closes the descriptor
    /// itself; closing it here could hand its number to another connection while that reader still
    /// uses it. The descriptor is Swifter's until `socketClosed`, which `openSockets` tracks.
    private func hangUp(_ session: WebSocketSession) {
        lock.lock()
        defer { lock.unlock() }
        guard openSockets.contains(ObjectIdentifier(session)),
              let descriptor = Self.fileDescriptor(of: session) else { return }
        shutdown(descriptor, SHUT_RDWR)
    }
}
