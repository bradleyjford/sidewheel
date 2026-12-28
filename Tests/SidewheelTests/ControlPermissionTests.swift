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

    func testStepsNameThePageToTurnItOnIn() {
        XCTAssertTrue(permission(26, 5).steps(limited: false).contains { $0.contains("Accessibility") })
        XCTAssertTrue(permission(27, 2).steps(limited: false).contains { $0.contains("Device Control") })
    }

    func testStepsWarnAboutChooseAppsOnlyWhereItExists() {
        XCTAssertFalse(permission(27, 2).steps(limited: false).contains { $0.contains("Choose Apps") })
        XCTAssertTrue(permission(27, 3).steps(limited: false).contains { $0.contains("Choose Apps") })
    }

    func testStepsStartByRemovingALimitedPermission() {
        let steps = permission(27, 3).steps(limited: true)
        XCTAssertEqual(steps.count, permission(27, 3).steps(limited: false).count + 1)
        XCTAssertTrue(steps[1].contains("−"))
    }
}
