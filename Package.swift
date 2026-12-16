// swift-tools-version:6.0
// Unit tests for the parts of LogiMouse that don't need a Mac: HID++ report parsing.
// The app itself is built with LogiMouse.xcodeproj.
// Run with:  swift test

import PackageDescription

let package = Package(
    name: "LogiMouse",
    targets: [
        .target(
            name: "LogiMouseCore",
            path: "LogiMouse",
            sources: ["HIDPPReport.swift"]
        ),
        .testTarget(
            name: "LogiMouseCoreTests",
            dependencies: ["LogiMouseCore"],
            path: "Tests/LogiMouseCoreTests"
        ),
    ]
)
