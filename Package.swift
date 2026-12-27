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
    dependencies: [
        // Only for Linux: on macOS the same code uses CryptoKit, which swift-crypto mirrors.
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
    ],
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
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
            path: "airsync-mac/Core/FeatureLogic"
        ),
        .testTarget(
            name: "FeatureLogicTests",
            dependencies: [
                "FeatureLogic",
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
            path: "Tests/FeatureLogicTests"
        ),
    ]
)

// Views without app types, rendered on macOS so pull requests can show them.
#if os(macOS)
package.targets += [
    .target(name: "CallAudioUI", dependencies: ["FeatureLogic"], path: "airsync-mac/Screens/CallAudio"),
    .testTarget(name: "CallAudioUITests", dependencies: ["CallAudioUI", "FeatureLogic"], path: "Tests/CallAudioUITests"),
]
#endif
