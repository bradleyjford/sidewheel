// swift-tools-version:6.0
// Unit tests for the parts of Sidewheel that don't need a Mac: HID++ report parsing.
// The app itself is built with Sidewheel.xcodeproj.
// Run with:  swift test

import PackageDescription

let package = Package(
    name: "Sidewheel",
    targets: [
        .target(
            name: "Sidewheel",
            path: "Sidewheel",
            sources: ["HIDPPReport.swift"]
        ),
        .testTarget(
            name: "SidewheelTests",
            dependencies: ["Sidewheel"],
            path: "Tests/SidewheelTests"
        ),
    ]
)
