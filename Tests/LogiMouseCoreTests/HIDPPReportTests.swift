import XCTest

@testable import LogiMouseCore

final class HIDPPReportTests: XCTestCase {
    func testRequestBytes() {
        let r = HIDPPReport(deviceIndex: 0xFF, featureIndex: 0, function: 0, softwareID: 0x0B, params: [0x1B, 0x04])
        XCTAssertEqual(r.bytes.count, HIDPPReport.longLength)
        XCTAssertEqual(Array(r.bytes.prefix(6)), [0x11, 0xFF, 0x00, 0x0B, 0x1B, 0x04])
        XCTAssertTrue(r.bytes.dropFirst(6).allSatisfy { $0 == 0 })
    }

    func testTooManyParamsAreCut() {
        let r = HIDPPReport(
            deviceIndex: 1, featureIndex: 2, function: 3, softwareID: 4, params: [UInt8](repeating: 7, count: 40))
        XCTAssertEqual(r.bytes.count, HIDPPReport.longLength)
    }

    func testParseRoundTrip() {
        let r = HIDPPReport(deviceIndex: 2, featureIndex: 9, function: 3, softwareID: 0x0B, params: [0, 0xC3, 0x23])
        XCTAssertEqual(HIDPPReport(bytes: r.bytes), r)
    }

    func testShortReportIsPadded() throws {
        let r = try XCTUnwrap(HIDPPReport(bytes: [0x10, 1, 0x8F, 0x05, 0x10, 0x02, 0x00]))
        XCTAssertEqual(r.params.count, HIDPPReport.paramCount)
        XCTAssertTrue(r.isError)
        XCTAssertEqual(r.failedFeatureIndex, 0x05)
    }

    func testHIDPP2ErrorNamesTheFailedFeature() throws {
        // 11 ix FF <feature index> <function|sw ID> <error code>
        let r = try XCTUnwrap(HIDPPReport(bytes: [0x11, 1, 0xFF, 0x09, 0x3B, 0x07] + [UInt8](repeating: 0, count: 14)))
        XCTAssertTrue(r.isError)
        XCTAssertEqual(r.failedFeatureIndex, 0x09)
    }

    func testRejectsOtherReports() {
        XCTAssertNil(HIDPPReport(bytes: []))
        XCTAssertNil(HIDPPReport(bytes: [0x11, 1, 2]))
        XCTAssertNil(HIDPPReport(bytes: [0x02, 0, 0, 0, 0, 0, 0, 0]))  // a plain mouse report
    }

    func testHeldControls() throws {
        let r = try XCTUnwrap(
            HIDPPReport(bytes: [0x11, 1, 9, 0x00, 0x00, 0xC3, 0x00, 0x56] + [UInt8](repeating: 0, count: 12)))
        XCTAssertEqual(r.function, 0)
        XCTAssertEqual(r.softwareID, 0)
        XCTAssertEqual(r.heldControls, [0x00C3, 0x0056])
    }

    func testRawXYIsSigned() throws {
        let r = try XCTUnwrap(
            HIDPPReport(bytes: [0x11, 1, 9, 0x10, 0xFF, 0xFE, 0x00, 0x05] + [UInt8](repeating: 0, count: 12)))
        XCTAssertEqual(r.function, 1)
        XCTAssertEqual(r.rawXY.dx, -2)
        XCTAssertEqual(r.rawXY.dy, 5)
    }

    // MARK: Battery

    func testBatteryPercent() {
        XCTAssertEqual(HIDPPBattery.percent([55, 0x08, 0, 0]), 55)
        XCTAssertEqual(HIDPPBattery.percent([100]), 100)
        XCTAssertNil(HIDPPBattery.percent([0, 0, 0]))  // unknown
        XCTAssertNil(HIDPPBattery.percent([180]))
        XCTAssertNil(HIDPPBattery.percent([]))
    }

    func testPointingDeviceTypes() {
        XCTAssertTrue(HIDPPBattery.isPointingDevice(type: 3))  // mouse
        XCTAssertTrue(HIDPPBattery.isPointingDevice(type: 5))  // trackball
        XCTAssertFalse(HIDPPBattery.isPointingDevice(type: 0))  // keyboard
    }

    // MARK: Receiver (HID++ 1.0)

    func testReceiverRegisterRequest() {
        XCTAssertEqual(
            ReceiverHIDPP.request(ReceiverHIDPP.getRegister, register: 0x00), [0x10, 0xFF, 0x81, 0x00, 0, 0, 0])
        XCTAssertEqual(
            ReceiverHIDPP.request(ReceiverHIDPP.setRegister, register: 0x00, value: ReceiverHIDPP.bytes(0x00_09_00)),
            [0x10, 0xFF, 0x80, 0x00, 0x00, 0x09, 0x00])
    }

    func testReceiverRegisterReply() {
        XCTAssertEqual(
            ReceiverHIDPP.reply([0x10, 0xFF, 0x81, 0x00, 0x00, 0x08, 0x00], to: 0x81, register: 0x00),
            .value([0x00, 0x08, 0x00]))
        XCTAssertEqual(
            ReceiverHIDPP.reply([0x10, 0xFF, 0x8F, 0x81, 0x00, 0x02, 0x00], to: 0x81, register: 0x00), .error)
        // Another register, another request, or a device behind the receiver
        XCTAssertNil(ReceiverHIDPP.reply([0x10, 0xFF, 0x81, 0x02, 0, 0, 0], to: 0x81, register: 0x00))
        XCTAssertNil(ReceiverHIDPP.reply([0x10, 0xFF, 0x80, 0x00, 0, 0, 0], to: 0x81, register: 0x00))
        XCTAssertNil(ReceiverHIDPP.reply([0x10, 0x01, 0x81, 0x00, 0, 0, 0], to: 0x81, register: 0x00))
    }

    func testReceiverFlagsRoundTrip() {
        XCTAssertEqual(ReceiverHIDPP.flags(ReceiverHIDPP.bytes(0x12_34_56)), 0x12_34_56)
        XCTAssertEqual(ReceiverHIDPP.flags([0x00, 0x08, 0x00]) | ReceiverHIDPP.wirelessNotifications, 0x00_09_00)
    }

    func testConnectionNotification() throws {
        let up = try XCTUnwrap(ReceiverHIDPP.connection([0x10, 0x02, 0x41, 0x04, 0x02, 0x23, 0x40]))
        XCTAssertEqual(up.slot, 2)
        XCTAssertTrue(up.connected)
        let down = try XCTUnwrap(ReceiverHIDPP.connection([0x10, 0x02, 0x41, 0x04, 0x42, 0x23, 0x40]))
        XCTAssertFalse(down.connected)
        XCTAssertNil(ReceiverHIDPP.connection([0x10, 0xFF, 0x41, 0x04, 0x02, 0, 0]))  // not a slot
        XCTAssertNil(ReceiverHIDPP.connection([0x11, 0x02, 0x41, 0x04, 0x02, 0, 0]))  // long report: HID++ 2.0
    }
}
