// swift-tools-version: 6.0
// Newborg Mac Utils — MIT licensed. No third-party dependencies.
import PackageDescription

/// exp-osize (experiment, not for main): optimize every Swift target for size in release builds.
let osize: [SwiftSetting] = [.unsafeFlags(["-Osize"], .when(configuration: .release))]

let package = Package(
    name: "NewborgMacUtils",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "NewborgMacUtils", targets: ["NewborgMacUtils"])
    ],
    targets: [
        // Async-signal-safe fatal-signal recorder. C, because a signal handler must not touch the
        // Swift runtime (allocation, retain/release, actor checks).
        .target(name: "NewborgCrashC", path: "Sources/NewborgCrashC"),
        .target(name: "NewborgCore", dependencies: ["NewborgCrashC"], path: "Sources/NewborgCore", swiftSettings: osize),
        .target(name: "ScreenshotModule", dependencies: ["NewborgCore"], path: "Sources/ScreenshotModule", swiftSettings: osize),
        .target(name: "WindowMenuModule", dependencies: ["NewborgCore"], path: "Sources/WindowMenuModule", swiftSettings: osize),
        .target(name: "SnapModule", dependencies: ["NewborgCore"], path: "Sources/SnapModule", swiftSettings: osize),
        .target(name: "DisplaysModule", dependencies: ["NewborgCore"], path: "Sources/DisplaysModule", swiftSettings: osize),
        .executableTarget(
            name: "NewborgMacUtils",
            dependencies: ["NewborgCore", "ScreenshotModule", "WindowMenuModule", "SnapModule", "DisplaysModule"],
            path: "Sources/NewborgMacUtils",
            swiftSettings: osize
        ),
        .testTarget(name: "NewborgCoreTests", dependencies: ["NewborgCore"], path: "Tests/NewborgCoreTests"),
        .testTarget(name: "ScreenshotModuleTests", dependencies: ["ScreenshotModule"], path: "Tests/ScreenshotModuleTests"),
        .testTarget(name: "WindowMenuModuleTests", dependencies: ["WindowMenuModule"], path: "Tests/WindowMenuModuleTests"),
        .testTarget(name: "SnapModuleTests", dependencies: ["SnapModule"], path: "Tests/SnapModuleTests"),
        .testTarget(name: "DisplaysModuleTests", dependencies: ["DisplaysModule"], path: "Tests/DisplaysModuleTests"),
    ],
    swiftLanguageModes: [.v6]
)
