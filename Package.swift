// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Baranka",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Baranka",
            path: "Sources/Baranka",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BarankaTests",
            dependencies: ["Baranka"],
            path: "Tests/BarankaTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
