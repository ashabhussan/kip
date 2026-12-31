// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kip",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "KipCore"),
        .executableTarget(name: "Kip", dependencies: ["KipCore"]),
        .testTarget(name: "KipCoreTests", dependencies: ["KipCore"]),
        .testTarget(name: "KipTests", dependencies: ["Kip"]),
    ],
    swiftLanguageModes: [.v5]
)
