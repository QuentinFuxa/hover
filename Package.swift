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
        .target(name: "DiveKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Hover", dependencies: ["DiveKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "HoverBench", dependencies: ["DiveKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DiveKitTests", dependencies: ["DiveKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
