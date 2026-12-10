// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "LeanLawBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "LeanLawBarCore",
            targets: ["LeanLawBarCore"]
        ),
        .executable(
            name: "LeanLawBar",
            targets: ["LeanLawBar"]
        )
    ],
    targets: [
        .target(
            name: "LeanLawBarCore"
        ),
        .executableTarget(
            name: "LeanLawBar",
            dependencies: ["LeanLawBarCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit")
            ]
        ),
        .testTarget(
            name: "LeanLawBarCoreTests",
            dependencies: ["LeanLawBarCore"]
        )
    ]
)
