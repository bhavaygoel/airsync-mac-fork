// swift-tools-version: 5.9
//
// The app is built with Xcode (AirSync.xcodeproj). This package only compiles the app's
// Foundation-only code on its own so it can be unit- and integration-tested with `swift test`,
// on macOS and on Linux, without building the app:
// - airsync-mac/Core/Peers: the platform-neutral multi-device layer.
// - airsync-mac/Core/FeatureLogic: decision logic of individual features.
// Both folders are also compiled into the app target (file-system synchronized group), so code
// there must not import AppKit, SwiftUI or app types.

import PackageDescription

let package = Package(
    name: "AirSyncPeerKit",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "PeerKit",
            path: "airsync-mac/Core/Peers"
        ),
        .testTarget(
            name: "PeerKitTests",
            dependencies: ["PeerKit"],
            path: "Tests/PeerKitTests"
        ),
        .target(
            name: "FeatureLogic",
            path: "airsync-mac/Core/FeatureLogic"
        ),
        .testTarget(
            name: "FeatureLogicTests",
            dependencies: ["FeatureLogic"],
            path: "Tests/FeatureLogicTests"
        ),
    ]
)
