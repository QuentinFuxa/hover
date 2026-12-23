// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Hover",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DiveKit", targets: ["DiveKit"]),
        .executable(name: "Hover", targets: ["Hover"]),
        .executable(name: "hover-bench", targets: ["HoverBench"]),
    ],
    targets: [
        // The same as in scripts/sparkle.sh.
        .binaryTarget(
            name: "Sparkle", url: "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"),
        .target(name: "DiveKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Hover", dependencies: ["DiveKit", "Sparkle"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "HoverBench", dependencies: ["DiveKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DiveKitTests", dependencies: ["DiveKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
