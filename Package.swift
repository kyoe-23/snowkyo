// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Snowkyo",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Snowkyo",
            path: "Sources/Snowkyo"
        )
    ]
)
