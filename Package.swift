// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Hafen",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Hafen",
            path: "Sources/Hafen"
        ),
        .testTarget(
            name: "HafenTests",
            dependencies: ["Hafen"],
            path: "Tests/HafenTests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
