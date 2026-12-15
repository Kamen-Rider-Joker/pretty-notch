// swift-tools-version: 5.10
import PackageDescription

// Xcode builds and packages the app. Tests link the same code without launching NSApplication.
let package = Package(
    name: "PrettyNotch",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PrettyNotch", path: "Sources", exclude: ["App/PrettyNotchApp.swift", "Resources"]),
        .testTarget(name: "PrettyNotchTests", dependencies: ["PrettyNotch"], path: "Tests"),
    ]
)
