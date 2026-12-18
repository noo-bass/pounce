// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Overlay",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "Overlay")]
)
