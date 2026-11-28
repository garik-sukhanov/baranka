// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Baranka",
    platforms: [.macOS(.v14)],
    products: [
        // Ядро руля: подключение, режим 900°, чтение осей и кнопок, отдача.
        // Его подключает полигон (github.com/garik-sukhanov/poligon) и любые другие игры.
        .library(name: "WheelKit", targets: ["WheelKit"]),
    ],
    targets: [
        .target(
            name: "WheelKit",
            path: "Sources/WheelKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Baranka",
            dependencies: ["WheelKit"],
            path: "Sources/Baranka",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WheelKitTests",
            dependencies: ["WheelKit"],
            path: "Tests/WheelKitTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
