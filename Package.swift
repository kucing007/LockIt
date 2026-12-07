// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LockIt",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LockItCore", targets: ["LockItCore"]),
        .executable(name: "LockItApp", targets: ["LockItApp"]),
        .executable(name: "lockit", targets: ["lockit"])
    ],
    targets: [
        .target(
            name: "LockItCore",
            path: "Sources/LockItCore"
        ),
        .executableTarget(
            name: "LockItApp",
            dependencies: ["LockItCore"],
            path: "Sources/LockItApp",
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("IOKit"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("IOBluetooth")
            ]
        ),
        .executableTarget(
            name: "lockit",
            dependencies: ["LockItCore"],
            path: "Sources/lockit"
        ),
        .testTarget(
            name: "LockItCoreTests",
            dependencies: ["LockItCore"],
            path: "Tests/LockItCoreTests"
        )
    ]
)
