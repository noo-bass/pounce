// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Overlay",
    platforms: [.macOS(.v14)],
    // Swift 5 mode: callbacks from URLSession, AVAudioEngine and Accessibility cross threads in ways Swift 6 checking rejects.
    targets: [.executableTarget(name: "Overlay", swiftSettings: [.swiftLanguageMode(.v5)])]
)
