// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Remo",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "remo",
            path: "Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "RemoTests",
            dependencies: [.target(name: "remo")],
            path: "Tests/RemoTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
