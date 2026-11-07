// swift-tools-version: 5.9
// Newborg Mac Utils — MIT licensed. No third-party dependencies.
import PackageDescription

let package = Package(
    name: "NewborgMacUtils",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "NewborgMacUtils", targets: ["NewborgMacUtils"])
    ],
    targets: [
        .target(name: "NewborgCore", path: "Sources/NewborgCore"),
        .target(name: "ScreenshotModule", dependencies: ["NewborgCore"], path: "Sources/ScreenshotModule"),
        .target(name: "WindowMenuModule", dependencies: ["NewborgCore"], path: "Sources/WindowMenuModule"),
        .target(name: "SnapModule", dependencies: ["NewborgCore"], path: "Sources/SnapModule"),
        .target(name: "DisplaysModule", dependencies: ["NewborgCore"], path: "Sources/DisplaysModule"),
        .executableTarget(
            name: "NewborgMacUtils",
            dependencies: ["NewborgCore", "ScreenshotModule", "WindowMenuModule", "SnapModule", "DisplaysModule"],
            path: "Sources/NewborgMacUtils"
        ),
        .testTarget(name: "NewborgCoreTests", dependencies: ["NewborgCore"], path: "Tests/NewborgCoreTests"),
        .testTarget(name: "ScreenshotModuleTests", dependencies: ["ScreenshotModule"], path: "Tests/ScreenshotModuleTests"),
        .testTarget(name: "WindowMenuModuleTests", dependencies: ["WindowMenuModule"], path: "Tests/WindowMenuModuleTests"),
        .testTarget(name: "SnapModuleTests", dependencies: ["SnapModule"], path: "Tests/SnapModuleTests"),
        .testTarget(name: "DisplaysModuleTests", dependencies: ["DisplaysModule"], path: "Tests/DisplaysModuleTests"),
    ],
    swiftLanguageVersions: [.v5]
)
