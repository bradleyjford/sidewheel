import Foundation
import XCTest

@testable import LogiMouseCore

final class MouseLogicTests: XCTestCase {
    private let mute = ButtonAction(kind: .mute)
    private let middle = ButtonAction(kind: .middleClick)

    // MARK: Buttons

    func testButtonNumbers() {
        XCTAssertEqual([2, 3, 4].map { Control(buttonNumber: $0) }, [.middle, .back, .forward])
        XCTAssertNil(Control(buttonNumber: 0))
        XCTAssertNil(Control(buttonNumber: 5))
    }

    func testDefaultPassesThrough() {
        var p = ButtonPresses()
        XCTAssertEqual(p.down(3, control: .back, action: .systemDefault), .pass)
        XCTAssertEqual(p.drag(3), .pass)
        XCTAssertEqual(p.up(3), .pass)
    }

    func testActionSwallowsTheWholePress() {
        var p = ButtonPresses()
        XCTAssertEqual(p.down(3, control: .back, action: mute), .run(mute))
        XCTAssertEqual(p.drag(3), .swallow)
        XCTAssertEqual(p.up(3), .swallow)
        XCTAssertEqual(p.up(3), .pass)  // forgotten once released
    }

    func testMiddleClickOnAnotherButton() {
        var p = ButtonPresses()
        XCTAssertEqual(p.down(4, control: .forward, action: middle), .middleClick)
        XCTAssertEqual(p.drag(4), .middleClick)
        XCTAssertEqual(p.up(4), .middleClick)
        XCTAssertFalse(p.releaseAll())
    }

    func testMiddleClickOnTheMiddleButtonIsLeftAlone() {
        var p = ButtonPresses()
        XCTAssertEqual(p.down(2, control: .middle, action: middle), .pass)
        XCTAssertEqual(p.up(2), .pass)
    }

    func testButtonsAreTrackedSeparately() {
        var p = ButtonPresses()
        _ = p.down(3, control: .back, action: mute)
        _ = p.down(4, control: .forward, action: middle)
        XCTAssertEqual(p.up(3), .swallow)
        XCTAssertEqual(p.up(4), .middleClick)
    }

    func testReleaseOfAnUnseenPressPassesThrough() {
        var p = ButtonPresses()
        XCTAssertEqual(p.up(3), .pass)
    }

    func testReleaseAll() {
        var p = ButtonPresses()
        _ = p.down(3, control: .back, action: mute)
        XCTAssertFalse(p.releaseAll())
        _ = p.down(4, control: .forward, action: middle)
        XCTAssertTrue(p.releaseAll())
        XCTAssertEqual(p.up(4), .pass)
    }

    func testSwapIsDecidedWhenPressed() {
        var s = SwappedPresses()
        XCTAssertTrue(s.isSwapped(0, .down, setting: true))
        XCTAssertTrue(s.isSwapped(0, .dragged, setting: false))  // turned off while held
        XCTAssertTrue(s.isSwapped(0, .up, setting: false))
        XCTAssertFalse(s.isSwapped(0, .down, setting: false))
        XCTAssertFalse(s.isSwapped(0, .up, setting: true))  // turned on while held
        XCTAssertFalse(s.isSwapped(1, .up, setting: true))  // pressed before watching
    }

    // MARK: Thumb wheel

    func testRollFiresAtOnceThenPerStep() {
        var r = ThumbWheelRoll()
        let t = Date(timeIntervalSince1970: 0)
        let counts = (0..<9).map { r.turned(5, direction: 1, step: 15, at: t.addingTimeInterval(Double($0) * 0.1)) }
        XCTAssertEqual(counts, [1, 0, 1, 0, 0, 1, 0, 0, 1])
    }

    func testPauseOrTurningBackStartsANewRoll() {
        var r = ThumbWheelRoll()
        let t = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(r.turned(1, direction: 1, step: 15, at: t), 1)
        XCTAssertEqual(r.turned(1, direction: 1, step: 15, at: t.addingTimeInterval(0.3)), 0)
        XCTAssertEqual(r.turned(-1, direction: -1, step: 15, at: t.addingTimeInterval(0.4)), 1)
        XCTAssertEqual(r.turned(-1, direction: -1, step: 15, at: t.addingTimeInterval(1)), 1)
        r.reset()
        XCTAssertEqual(r.turned(-1, direction: -1, step: 15, at: t.addingTimeInterval(1.1)), 1)
    }

    // MARK: Gestures

    func testClickWithoutMovement() {
        var g = GestureTracker()
        g.down()
        XCTAssertNil(g.moved(GestureTracker.threshold - 1, 0))
        XCTAssertEqual(g.up(), .gestureClick)
    }

    func testDirections() {
        for (x, y, expected) in [
            (70, 10, Control.gestureRight), (-70, 10, .gestureLeft),
            (10, 70, .gestureDown), (10, -70, .gestureUp),
        ] {
            var g = GestureTracker()
            g.down()
            XCTAssertEqual(g.moved(x, y), expected)
            XCTAssertNil(g.moved(x, y))  // once per press
            XCTAssertNil(g.up())  // and no click as well
        }
    }

    func testMovementAddsUp() {
        var g = GestureTracker()
        g.down()
        XCTAssertNil(g.moved(30, 0))
        XCTAssertEqual(g.moved(30, 0), .gestureRight)
        _ = g.up()
        g.down()
        XCTAssertNil(g.moved(30, 0))  // a new press starts from nothing
    }

    func testMovementNeedsThePress() {
        var g = GestureTracker()
        XCTAssertNil(g.moved(100, 0))
        g.down()
        g.cancel()
        XCTAssertNil(g.moved(100, 0))
    }
}
