// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Remo",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../app-kit"),
    ],
    targets: [
        .executableTarget(
            name: "Remo",
            dependencies: [.product(name: "MacAppKit", package: "app-kit")],
            path: "Sources/Remo"
        ),
        .testTarget(
            name: "RemoTests",
            dependencies: ["Remo"],
            path: "Tests"
        ),
    ]
)
