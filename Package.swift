// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Remo",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Remo",
            path: "Sources/Remo"
        ),
        .testTarget(
            name: "RemoTests",
            dependencies: ["Remo"],
            path: "Tests"
        ),
    ]
)
