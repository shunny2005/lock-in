// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LockIn",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LockInCore", targets: ["LockInCore"]),
        .executable(name: "LockIn", targets: ["LockIn"]),
        .executable(name: "lockinctl", targets: ["lockin-cli"]),
    ],
    targets: [
        .target(name: "LockInCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "LockIn", dependencies: ["LockInCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "lockin-cli", dependencies: ["LockInCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "LockInCoreTests", dependencies: ["LockInCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
