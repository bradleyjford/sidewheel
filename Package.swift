// swift-tools-version:6.0
// Unit tests for the parts of LogiMouse that don't need a Mac: the settings model, HID++
// report parsing, and the decisions about buttons, thumb wheel and gestures. The app itself is built with LogiMouse.xcodeproj.
// Run with:  swift test

import PackageDescription

let package = Package(
    name: "LogiMouse",
    targets: [
        .target(
            name: "LogiMouseCore",
            path: "LogiMouse",
            sources: ["Settings.swift", "HIDPPReport.swift", "MouseLogic.swift"]
        ),
        .testTarget(
            name: "LogiMouseCoreTests",
            dependencies: ["LogiMouseCore"],
            path: "Tests/LogiMouseCoreTests"
        ),
    ]
)
