// swift-tools-version: 5.9
//
// The app is built with Xcode (AirSync.xcodeproj). This package only compiles the app's
// platform-neutral device code (airsync-mac/Core/Peers) on its own so it can be unit- and
// integration-tested with `swift test`, on macOS and on Linux, without building the app.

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
    ]
)
