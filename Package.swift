// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WALLE",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WALLE", path: "Sources/WALLE")
    ]
)
