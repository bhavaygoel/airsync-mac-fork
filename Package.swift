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
        // The phone's side of the secure channel, for both test targets.
        .target(
            name: "PhoneSimulator",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
            path: "Tests/PhoneSimulator"
        ),
        .testTarget(
            name: "PeerKitTests",
            dependencies: [
                "PeerKit", "FeatureLogic", "PhoneSimulator",
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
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
                "FeatureLogic", "PhoneSimulator",
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
            path: "Tests/FeatureLogicTests"
        ),
    ]
)

// Views without app types, rendered on macOS so pull requests can show them.
#if os(macOS)
package.targets += [
    .target(name: "CallAudioUI", path: "airsync-mac/Screens/CallAudio"),
    .testTarget(name: "CallAudioUITests", dependencies: ["CallAudioUI"], path: "Tests/CallAudioUITests"),
]
#endif
