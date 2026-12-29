// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipboardCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "ClipboardCore", targets: ["ClipboardCore"])],
    targets: [
        .target(name: "ClipboardCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ClipboardCoreTests", dependencies: ["ClipboardCore"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
