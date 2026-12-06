// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ListingSnap",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ListingSnapCore", targets: ["ListingSnapCore"]),
    ],
    targets: [
        // Capture, change detection and storage. No interface.
        .target(
            name: "ListingSnapCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Command-line front end, for exercising the core without the app.
        .executableTarget(
            name: "ListingSnapCLI",
            dependencies: ["ListingSnapCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "ListingSnapMCP",
            dependencies: ["ListingSnapCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ListingSnapCoreTests",
            dependencies: ["ListingSnapCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
