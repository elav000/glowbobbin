// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GlowBobbin",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "GlowBobbin",
            path: "Sources/GlowBobbin",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "GlowBobbinTests",
            dependencies: ["GlowBobbin"],
            path: "Tests/GlowBobbinTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
