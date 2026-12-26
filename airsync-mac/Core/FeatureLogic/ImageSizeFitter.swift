//
//  ImageSizeFitter.swift
//  airsync-mac
//
//  Finds the first JPEG quality and scale that brings an image under a byte limit.
//  Encoding is injected, so the search is testable without real images.
//

import Foundation

nonisolated enum ImageSizeFitter {
    struct Attempt: Equatable {
        let scale: Double
        let quality: Double
    }

    /// Tried in order: full size at falling quality, then smaller sizes. A screenshot usually
    /// fits on the first or second try.
    static let attempts: [Attempt] = {
        var list: [Attempt] = []
        for scale in [1.0, 0.75, 0.5, 0.35, 0.25] {
            for quality in [0.85, 0.7, 0.55] {
                list.append(Attempt(scale: scale, quality: quality))
            }
        }
        return list
    }()

    /// Returns the first encoding no larger than `maxBytes`, or nil if none fits.
    static func fit(maxBytes: Int, encode: (Attempt) -> Data?) -> Data? {
        for attempt in attempts {
            if let data = encode(attempt), data.count <= maxBytes {
                return data
            }
        }
        return nil
    }
}
