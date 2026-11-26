// swift-tools-version: 6.2
// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import PackageDescription

let package = Package(
    name: "VisionHDMICore",
    platforms: [.macOS(.v26), .visionOS(.v26)],
    products: [
        .library(name: "VisionHDMICore", targets: ["VisionHDMICore"]),
        .library(name: "RemotePlayKit", targets: ["RemotePlayKit"]),
        .library(name: "RemotePlayCenterKit", targets: ["RemotePlayCenterKit"]),
    ],
    targets: [
        .target(name: "VisionHDMICore", resources: [.process("Resources")]),
        .testTarget(name: "VisionHDMICoreTests", dependencies: ["VisionHDMICore"]),
        // chiaki-ng's core and our C bridge over it, built by RemotePlay/build.zsh.
        .binaryTarget(name: "VCRemotePlay", path: "Binaries/VCRemotePlay.xcframework"),
        .target(
            name: "RemotePlayKit",
            // The game's sound plays through the capture viewer's buffer.
            dependencies: ["VCRemotePlay", "VisionHDMICore", "RemotePlayNotices"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        // The licence texts of what the framework is built from, so every app
        // that links it carries them. RemotePlay/build.zsh fills Licences.
        .target(name: "RemotePlayNotices", path: "Notices", resources: [.copy("Licences")]),
        .testTarget(name: "RemotePlayKitTests", dependencies: ["RemotePlayKit", "RemotePlayNotices"]),
        // Remote Play for a whole app: who plays, the consoles, pairing and
        // the one session. It reaches the core through RemotePlayKit, and in
        // its tests through a stand-in.
        .target(name: "RemotePlayCenterKit", dependencies: ["VisionHDMICore", "RemotePlayKit"]),
        .testTarget(name: "RemotePlayCenterKitTests", dependencies: ["RemotePlayCenterKit", "RemotePlayKit", "VisionHDMICore"]),
    ]
)
