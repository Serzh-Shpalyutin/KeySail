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
        .target(name: "KeySailCapture"),
        // Debug builds from Xcode/SwiftPM are for contributors.
        .executableTarget(
            name: "KeySailApp",
            dependencies: ["KeySailCore", "KeySailMac", "KeySailCapture", "Sparkle"],
            swiftSettings: [.define("KEYSAIL_DEVELOPER_TOOLS", .when(configuration: .debug))]
        ),
        // Official, checksum-pinned binary. No other external dependency is added.
        .binaryTarget(name: "Sparkle", url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip", checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"),
        .testTarget(name: "KeySailCaptureTests", dependencies: ["KeySailCapture"]),
        .testTarget(name: "KeySailCoreTests", dependencies: ["KeySailCore"]),
        .testTarget(name: "KeySailMacTests", dependencies: ["KeySailMac", "KeySailCore"])
    ]
)
