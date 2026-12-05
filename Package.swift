// swift-tools-version: 6.2
import PackageDescription

// Every target builds with the same strict settings: warnings are errors, and imports and existentials are explicit.
let strict: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let yams: Target.Dependency = .product(name: "Yams", package: "Yams")
let argumentParser: Target.Dependency = .product(name: "ArgumentParser", package: "swift-argument-parser")

func core(_ name: String, _ dependencies: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: dependencies, path: "Sources/Core/\(name)", swiftSettings: strict)
}

func feature(_ name: String, _ dependencies: [Target.Dependency]) -> Target {
    .target(name: name, dependencies: ["DesignSystem"] + dependencies, path: "Sources/Features/\(name)", swiftSettings: strict)
}

func tests(_ module: String, _ dependencies: [Target.Dependency] = []) -> Target {
    .testTarget(
        name: "\(module)Tests",
        dependencies: [.byName(name: module), "TestSupport"] + dependencies,
        path: "Tests/\(module)Tests",
        swiftSettings: strict
    )
}

let package = Package(
    name: "GiveMySpaceBack",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RuleFormat", targets: ["RuleFormat"]),
        .library(name: "CleanEngine", targets: ["CleanEngine"]),
        .executable(name: "gmsb", targets: ["gmsb"]),
        .executable(name: "GiveMySpaceBack", targets: ["GiveMySpaceBack"]),
        .executable(name: "Snapshots", targets: ["Snapshots"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", .upToNextMajor(from: "6.2.0")),
        .package(url: "https://github.com/apple/swift-argument-parser.git", .upToNextMajor(from: "1.8.0")),
        .package(url: "https://github.com/sparkle-project/Sparkle", .upToNextMajor(from: "2.9.0")),
    ],
    targets: [
        // Core: no UI.
        core("Platform", [yams]),
        core("RuleFormat", ["Platform", yams]),
        core("CleanEngine", ["RuleFormat", "Platform"]),
        core("RuleTesting", ["RuleFormat", "CleanEngine", "Platform", yams]),
        core("AppInventory", ["Platform", yams]),
        core("Maintenance", ["Platform"]),
        core("DiskUsage", ["Platform"]),
        core("FolderNotes", ["RuleFormat", yams]),

        // UI building blocks shared by every tab.
        .target(name: "DesignSystem", dependencies: ["RuleFormat", "Platform"], path: "Sources/UI/DesignSystem", swiftSettings: strict),

        // One module per tab: its model and its views.
        feature("CleanFeature", ["CleanEngine", "DiskUsage", "RuleFormat", "Platform"]),
        feature("AppsFeature", ["AppInventory", "Platform"]),
        feature("DiskMapFeature", ["DiskUsage", "Platform", "FolderNotes"]),
        feature("OptimizeFeature", ["Maintenance"]),
        feature("RulesFeature", ["CleanEngine", "RuleTesting", "RuleFormat", "Platform"]),

        // The app shell: window, tabs, settings and the state that wires the features together.
        .target(
            name: "AppShell",
            dependencies: [
                "DiskUsage",
                "DesignSystem", "CleanFeature", "AppsFeature", "DiskMapFeature", "OptimizeFeature", "RulesFeature",
                "CleanEngine", "AppInventory", "Platform", .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/App/AppShell",
            swiftSettings: strict
        ),

        // Executables.
        .executableTarget(
            name: "GiveMySpaceBack",
            dependencies: ["AppShell", "AppsFeature"],
            path: "Sources/App/GiveMySpaceBack",
            swiftSettings: strict
        ),
        .executableTarget(
            name: "gmsb",
            dependencies: [
                "RuleTesting", "CleanEngine", "RuleFormat", "Platform", "FolderNotes", argumentParser,
            ],
            path: "Sources/App/gmsb",
            swiftSettings: strict
        ),
        // Renders every screen offscreen to PNGs for UI checks; never shipped.
        .executableTarget(
            name: "Snapshots",
            dependencies: [
                "AppShell", "DiskMapFeature", "DiskUsage", "AppsFeature", "CleanFeature",
                "DesignSystem",
                "Platform", "TestSupport",
            ],
            path: "Sources/App/Snapshots",
            swiftSettings: strict
        ),

        // Tests.
        .target(
            name: "TestSupport", dependencies: ["CleanEngine", "RuleFormat", "Platform"], path: "Tests/TestSupport", swiftSettings: strict),
        tests("Platform"),
        tests("RuleFormat", ["Platform"]),
        tests("CleanEngine", ["RuleFormat", "Platform"]),
        tests("RuleTesting", ["RuleFormat", "CleanEngine"]),
        tests("AppInventory", ["Platform"]),
        tests("Maintenance", ["Platform"]),
        tests("DiskUsage"),
        tests("FolderNotes", ["RuleFormat"]),
        tests("CleanFeature", ["CleanEngine", "DiskUsage", "RuleFormat", "Platform"]),
        tests("DesignSystem", ["DiskUsage"]),
        tests("OptimizeFeature", ["Maintenance"]),
        tests("AppsFeature", ["AppInventory", "Platform"]),
        tests("DiskMapFeature", ["DesignSystem", "DiskUsage", "Platform", "FolderNotes"]),
        tests("RulesFeature", ["CleanEngine", "CleanFeature", "RuleFormat"]),
        // Runs the built command line in a sandbox; depends on it so `swift test` builds it.
        tests("gmsb", ["Platform"]),
        // Every tab at once on one fake home.
        tests(
            "AppShell",
            [
                "AppsFeature", "AppInventory", "CleanEngine", "CleanFeature", "DiskMapFeature", "DiskUsage", "OptimizeFeature",
                "Maintenance", "Platform", "RuleFormat", "RulesFeature",
            ]),
    ]
)
