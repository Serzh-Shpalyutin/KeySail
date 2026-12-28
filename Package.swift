// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeySail",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "KeySailCore", targets: ["KeySailCore"]),
        .executable(name: "KeySail", targets: ["KeySailApp"])
    ],
    targets: [
        .target(name: "KeySailCore"),
        .target(name: "KeySailMac", dependencies: ["KeySailCore"]),
        // Debug builds from Xcode/SwiftPM are for contributors.
        .executableTarget(
            name: "KeySailApp",
            dependencies: ["KeySailCore", "KeySailMac"],
            swiftSettings: [.define("KEYSAIL_DEVELOPER_TOOLS", .when(configuration: .debug))]
        ),
        .testTarget(name: "KeySailCoreTests", dependencies: ["KeySailCore"]),
        .testTarget(name: "KeySailMacTests", dependencies: ["KeySailMac", "KeySailCore"])
    ]
)
