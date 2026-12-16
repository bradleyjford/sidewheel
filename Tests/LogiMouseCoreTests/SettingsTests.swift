import Foundation
import XCTest

@testable import LogiMouseCore

final class SettingsTests: XCTestCase {
    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    func testRoundTrip() throws {
        let s = Settings.initial
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)), s)
    }

    func testMissingFieldsUseDefaults() throws {
        let s = try decode(#"{"pointer":{"custom":true}}"#)
        XCTAssertTrue(s.pointer.custom)
        XCTAssertEqual(s.pointer.speed, PointerSettings().speed)
        XCTAssertEqual(s.scroll, ScrollSettings())
        XCTAssertEqual(s.actions, [:])
        XCTAssertFalse(s.swapButtons)
    }

    func testBadEntriesAreDroppedNotEverything() throws {
        let s = try decode(
            """
            {"actions": {"back": {"kind": "teleport"}, "forward": {"kind": "forward"}},
             "apps": [{"name": "no bundle ID"}, {"bundleID": "a.b", "actions": {"middle": {"kind": "mute"}}}],
             "swapButtons": true}
            """)
        XCTAssertNil(s.actions["back"])
        XCTAssertEqual(s.actions["forward"]?.kind, .forward)
        XCTAssertEqual(s.apps.map(\.bundleID), ["a.b"])
        XCTAssertEqual(s.apps[0].name, "a.b")
        XCTAssertEqual(s.apps[0].actions["middle"]?.kind, .mute)
        XCTAssertTrue(s.swapButtons)
    }

    func testValidationClampsNumbers() throws {
        let s = try decode(#"{"pointer":{"speed":1e308,"linearSpeed":-5},"scroll":{"speed":1e308,"thumbWheelStep":0}}"#)
            .validated()
        XCTAssertEqual(s.pointer.speed, PointerSettings.speedRange.upperBound)
        XCTAssertEqual(s.pointer.linearSpeed, PointerSettings.linearSpeedRange.lowerBound)
        XCTAssertEqual(s.scroll.speed, ScrollSettings.speedRange.upperBound)
        XCTAssertEqual(s.scroll.thumbWheelStep, ScrollSettings.thumbWheelStepRange.lowerBound)
    }

    func testValidationDropsUnknownControlsAndDuplicateApps() {
        var s = Settings()
        s.actions = ["middle": ButtonAction(kind: .mute), "bogus": ButtonAction(kind: .mute)]
        s.apps = [
            AppProfile(bundleID: "a.b", name: "First"), AppProfile(bundleID: "a.b", name: "Second"),
            AppProfile(bundleID: "", name: "Empty"),
        ]
        let v = s.validated()
        XCTAssertEqual(Set(v.actions.keys), ["middle"])
        XCTAssertEqual(v.apps.map(\.name), ["First"])
    }

    func testValidationRestrictsShortcuts() {
        let wild = ButtonAction(
            kind: .shortcut,
            shortcut: KeyShortcut(keyCode: 12, modifiers: .max, display: String(repeating: "x", count: 500)))
        let v = wild.validated()
        XCTAssertEqual(v.shortcut?.modifiers, KeyShortcut.allowedModifiers)
        XCTAssertEqual(v.shortcut?.display.count, 32)

        let badKey = ButtonAction(kind: .shortcut, shortcut: KeyShortcut(keyCode: 999, modifiers: 0, display: ""))
        XCTAssertNil(badKey.validated().shortcut)
        XCTAssertEqual(badKey.validated().kind, .shortcut)

        let stray = ButtonAction(kind: .mute, shortcut: KeyShortcut(keyCode: 1, modifiers: 0, display: ""))
        XCTAssertNil(stray.validated().shortcut)
    }

    func testValidationKeepsDefaults() {
        XCTAssertEqual(Settings.initial.validated(), Settings.initial)
    }

    func testAppOverridesFallBackToAllApps() {
        var s = Settings()
        s.actions["back"] = ButtonAction(kind: .back)
        s.apps = [AppProfile(bundleID: "a.b", name: "A", actions: ["forward": ButtonAction(kind: .mute)])]
        XCTAssertEqual(s.action(for: .back, app: "a.b").kind, .back)
        XCTAssertEqual(s.action(for: .forward, app: "a.b").kind, .mute)
        XCTAssertEqual(s.action(for: .forward, app: "other").kind, .systemDefault)
        XCTAssertEqual(s.action(for: .middle, app: nil).kind, .systemDefault)
    }

    func testSystemScalingIsSafe() {
        XCTAssertEqual(PointerSettings.systemScaling(nil), 0.6875)
        XCTAssertEqual(PointerSettings.systemScaling(.nan), 0.6875)
        XCTAssertEqual(PointerSettings.systemScaling(.infinity), 0.6875)
        XCTAssertEqual(PointerSettings.systemScaling(-.infinity), 0.6875)
        XCTAssertEqual(PointerSettings.systemScaling(1e308), 3)
        XCTAssertEqual(PointerSettings.systemScaling(-1e308), -1)
        XCTAssertEqual(PointerSettings.systemScaling(-1), -1)
        XCTAssertEqual(PointerSettings.systemScaling(1.5), 1.5)
    }

    func testGestureUsage() {
        var s = Settings()
        XCTAssertFalse(s.usesGestureButton)
        s.apps = [AppProfile(bundleID: "a.b", name: "A", actions: ["gestureClick": ButtonAction(kind: .mute)])]
        XCTAssertTrue(s.usesGestureButton)
        XCTAssertFalse(s.usesGestureMovement)
        s.actions["gestureUp"] = ButtonAction(kind: .missionControl)
        XCTAssertTrue(s.usesGestureMovement)
        XCTAssertTrue(s.usesGestureClick)
        s.apps = []
        XCTAssertFalse(s.usesGestureClick)
        XCTAssertTrue(s.usesGestureButton)
    }
}
