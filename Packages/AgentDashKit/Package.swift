// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentDashKit",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "AgentDashKit", targets: [
            "ADCore", "ADAdapters", "ADStore", "ADIngest", "ADSearch",
            "ADInsights", "ADPrivacy", "ADPricing", "ADZstd", "ADIsland", "ADBridgeKit", "ADHooksKit"
        ]),
        .executable(name: "AgentDashPricingTool", targets: ["ADPriceTool"]),
        .executable(name: "adb-hook", targets: ["ADHookCLI"]),
        .executable(name: "adb-hooks", targets: ["ADHooksCLI"])
    ],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1")],
    targets: [
        .target(name: "CZstd", exclude: ["Vendor"], publicHeadersPath: "include"),
        .target(name: "ADZstd", dependencies: ["CZstd"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADCore", swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADIsland", dependencies: ["ADCore", "ADStore", "ADPrivacy", "ADBridgeKit"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADIslandTests", dependencies: ["ADIsland", "ADCore", "ADStore", "ADBridgeKit"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADAdapters", dependencies: ["ADCore"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADStore", dependencies: ["ADCore", "ADPrivacy", .product(name: "GRDB", package: "GRDB.swift")],
                resources: [.process("Resources")], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADIngest", dependencies: ["ADCore", "ADAdapters", "ADStore", "ADZstd"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADSearch", dependencies: ["ADCore", "ADStore", "ADPrivacy"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADInsights", dependencies: ["ADCore", "ADStore", "ADPrivacy"],
                resources: [.process("Resources")], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADBridgeKit"),
        .executableTarget(name: "ADHookCLI", dependencies: ["ADBridgeKit"]),
        // The installer, shared by the user-run CLI and the App's confirmed
        // Settings action (DEV-161). The agent-invoked adb-hook never links it.
        .target(name: "ADHooksKit", dependencies: ["ADBridgeKit"]),
        .executableTarget(name: "ADHooksCLI", dependencies: ["ADBridgeKit", "ADHooksKit"]),
        .testTarget(name: "ADBridgeKitTests", dependencies: ["ADBridgeKit", "ADHooksKit", "ADHooksCLI"]),
        .target(name: "ADPrivacy", dependencies: ["ADCore", "ADBridgeKit"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .target(name: "ADPricing", dependencies: ["ADCore"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .executableTarget(name: "ADPriceTool", dependencies: ["ADCore", "ADPricing", "ADPrivacy",
                                                             .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "ADPricingTests", dependencies: ["ADPricing", "ADCore"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADSearchTests", dependencies: ["ADSearch", "ADStore", "ADCore", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADPrivacyTests", dependencies: ["ADPrivacy"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADZstdTests", dependencies: ["ADZstd"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADIngestTests", dependencies: ["ADIngest", "ADAdapters", "ADCore", "ADStore", "ADPricing",
                                                          .product(name: "GRDB", package: "GRDB.swift")],
                    swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADCoreTests", dependencies: ["ADCore"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADInsightsTests", dependencies: ["ADInsights", "ADCore", "ADStore"], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(name: "ADStoreTests", dependencies: ["ADStore", "ADCore", "ADPricing", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: [.enableExperimentalFeature("StrictConcurrency")])
    ],
    swiftLanguageModes: [.v6]
)
