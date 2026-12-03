// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SoundQuar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SoundQuar",
            path: "Sources/SoundQuar"
        )
    ]
)
