// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Dropblip",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Dropblip", targets: ["Dropblip"]),
        .executable(name: "dropblip-lint", targets: ["dropblip-lint"]),
        .library(name: "DropblipCore", targets: ["DropblipCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
    ],
    targets: [
        // Platform-independent: config loading, key normalisation, matching, templates.
        .target(
            name: "DropblipCore",
            dependencies: ["Yams"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The menu bar app (AppKit).
        .executableTarget(
            name: "Dropblip",
            dependencies: ["DropblipCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Command line tool that loads extensions and reports compatibility problems.
        .executableTarget(
            name: "dropblip-lint",
            dependencies: ["DropblipCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "DropblipCoreTests",
            dependencies: ["DropblipCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
