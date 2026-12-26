import Foundation
import XCTest

@testable import Sidewheel

final class ControlPermissionTests: XCTestCase {
    private func permission(_ major: Int, _ minor: Int) -> ControlPermission {
        ControlPermission(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
    }

    func testNameFollowsTheMacOSVersion() {
        XCTAssertEqual(permission(14, 0).name, "Accessibility")
        XCTAssertEqual(permission(26, 5).name, "Accessibility")
        XCTAssertEqual(permission(27, 0).name, "Device Control and Data Access")
        XCTAssertEqual(permission(27, 2).name, "Device Control and Data Access")
        XCTAssertEqual(permission(27, 3).name, "System & App Protection Override")
        XCTAssertEqual(permission(28, 0).name, "System & App Protection Override")
    }

    func testCanBeLimitedFromMacOS27_3() {
        XCTAssertFalse(permission(26, 5).canBeLimited)
        XCTAssertFalse(permission(27, 2).canBeLimited)
        XCTAssertTrue(permission(27, 3).canBeLimited)
        XCTAssertTrue(permission(28, 0).canBeLimited)
    }

    func testHelpOnlyWhereTheAppMustBeAddedByHand() {
        XCTAssertNil(permission(26, 5).help)
        XCTAssertNil(permission(27, 2).help)
        XCTAssertNotNil(permission(27, 3).help)
        XCTAssertNotNil(permission(28, 0).help)
    }
}
