// swift-tools-version:5.9
import PackageDescription

let core: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK"])]

let package = Package(
    name: "Netmettle",
    platforms: [.macOS(.v14)],
    targets: [
        // Neural engine, simulator, road tests and language task. No UI.
        .target(name: "NeuroCore", swiftSettings: core),
        // The SwiftUI + SceneKit app.
        .executableTarget(name: "Netmettle", dependencies: ["NeuroCore"]),
        // Headless self-test and benchmark over the same core.
        .executableTarget(name: "neurobench", dependencies: ["NeuroCore"]),
    ]
)
