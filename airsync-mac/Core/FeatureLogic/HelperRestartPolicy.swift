//
//  HelperRestartPolicy.swift
//  airsync-mac
//
//  How long to wait before starting a helper process again after it stopped. Quick retries come
//  first; after that the helper is still retried, slowly, instead of being given up on.
//

import Foundation

enum HelperRestartPolicy {
    /// Retries that use the short, growing delay.
    static let quickRetries = 10
    /// The delay once the quick retries are used up.
    static let slowRetryDelay: TimeInterval = 30

    /// - Parameter attempt: the retry about to be made, counting from 1 since the helper last
    ///   delivered data.
    static func delay(forAttempt attempt: Int) -> TimeInterval {
        guard attempt > quickRetries else { return min(Double(max(attempt, 1)) * 0.5, 3.0) }
        return slowRetryDelay
    }
}
