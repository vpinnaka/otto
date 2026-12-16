// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sweep",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SweepCore", targets: ["SweepCore"]),
        .executable(name: "sweep", targets: ["sweep"]),
        .executable(name: "SweepApp", targets: ["SweepApp"]),
    ],
    targets: [
        // All behaviour lives here. No UI, and no path is ever resolved from the
        // environment: callers pass the home folder in, which is what makes the
        // destructive code testable against throwaway fixture trees.
        .target(name: "SweepCore"),

        // Thin command-line front end over SweepCore.
        .executableTarget(name: "sweep", dependencies: ["SweepCore"]),

        // Menu bar app + main window (AppKit lifecycle, SwiftUI views).
        .executableTarget(name: "SweepApp", dependencies: ["SweepCore"]),

        .testTarget(name: "SweepCoreTests", dependencies: ["SweepCore"]),
    ]
)
