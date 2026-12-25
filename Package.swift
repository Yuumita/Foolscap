// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Foolscap",
    platforms: [.macOS(.v14)],
    targets: [
        // Everything that isn't UI: strokes, timing, editing rules, Metal ink renderer, video export.
        .target(name: "FoolscapCore"),
        .executableTarget(
            name: "Foolscap", dependencies: ["FoolscapCore"],
            // Lets release builds compile the UI files in parallel. The engine keeps full optimisation.
            swiftSettings: [.unsafeFlags(["-no-whole-module-optimization"], .when(configuration: .release))]),
        // Run these with scripts/test.sh.
        .testTarget(name: "FoolscapCoreTests", dependencies: ["FoolscapCore"], exclude: ["Fixtures"]),
    ],
    swiftLanguageModes: [.v5]
)
