//
//  ForkConfiguration.swift
//  airsync-mac
//
//  Settings that differ between this personal fork and the official AirSync release.
//

import Foundation

enum ForkConfiguration {
    /// The fork has no update feed of its own. Sparkle would otherwise check the official
    /// appcast and offer to replace this build with the upstream release, losing the fork's
    /// changes, so automatic and manual update checks stay off.
    static let isSparkleUpdaterEnabled = false
}
