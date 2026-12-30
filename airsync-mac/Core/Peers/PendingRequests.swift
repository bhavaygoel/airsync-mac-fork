//
//  PendingRequests.swift
//  airsync-mac
//
//  Fork: requests to a device that wait for one answer or a timeout. Each request has its own
//  ticket, so an old request's timeout can't end a newer one for the same thing. Pure logic.
//

import Foundation

struct PendingRequests<Answer> {
    typealias Completion = (Answer) -> Void
    struct Ticket: Equatable { fileprivate let number: Int }

    private var waiting: [String: (ticket: Ticket, completions: [Completion])] = [:]
    private var next = 0

    func isWaiting(for id: String) -> Bool { waiting[id] != nil }

    /// Adds a waiter. Returns a ticket when the device has to be asked, nil when it was already.
    mutating func add(_ id: String, _ completion: @escaping Completion) -> Ticket? {
        if waiting[id] != nil {
            waiting[id]?.completions.append(completion)
            return nil
        }
        next += 1
        let ticket = Ticket(number: next)
        waiting[id] = (ticket, [completion])
        return ticket
    }

    /// The answer arrived: whoever waits for `id`.
    mutating func finish(_ id: String) -> [Completion] {
        waiting.removeValue(forKey: id)?.completions ?? []
    }

    /// The request with this ticket ran out of time. Empty when it was answered already.
    mutating func expire(_ id: String, _ ticket: Ticket) -> [Completion] {
        guard waiting[id]?.ticket == ticket else { return [] }
        return finish(id)
    }
}
