// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ListingSnap",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ListingSnap",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
