// The layout of HID++ reports: 2.0 for the mouse, 1.0 for the receiver itself.
// Kept free of IOKit so it can be unit tested.

/// A HID++ report. Requests are always long reports (0x11, 20 bytes). Replies and
/// notifications can also be short (0x10, 7 bytes): their parameters are zero-padded.
struct HIDPPReport: Equatable {
    static let shortID: UInt8 = 0x10
    static let longID: UInt8 = 0x11
    static let longLength = 20
    static let paramCount = 16

    var deviceIndex: UInt8
    var featureIndex: UInt8
    var function: UInt8  // 0-15
    var softwareID: UInt8  // 0-15; 0 means a notification from the device
    var params: [UInt8]  // always paramCount bytes

    init(deviceIndex: UInt8, featureIndex: UInt8, function: UInt8, softwareID: UInt8, params: [UInt8] = []) {
        self.deviceIndex = deviceIndex
        self.featureIndex = featureIndex
        self.function = function & 0x0F
        self.softwareID = softwareID & 0x0F
        self.params = Self.padded(params)
    }

    /// Parses a report from the device. Nil if it isn't a HID++ report.
    init?(bytes: [UInt8]) {
        guard bytes.count >= 7, bytes[0] == Self.shortID || bytes[0] == Self.longID else { return nil }
        deviceIndex = bytes[1]
        featureIndex = bytes[2]
        function = bytes[3] >> 4
        softwareID = bytes[3] & 0x0F
        params = Self.padded(Array(bytes.dropFirst(4)))
    }

    private static func padded(_ p: [UInt8]) -> [UInt8] {
        Array(p.prefix(paramCount)) + [UInt8](repeating: 0, count: max(0, paramCount - p.count))
    }

    /// The bytes to send, as a long report
    var bytes: [UInt8] {
        [Self.longID, deviceIndex, featureIndex, function << 4 | softwareID] + params
    }

    /// An error reply: HID++ 2.0 (0xFF) or 1.0 (0x8F, e.g. "no device at this index")
    var isError: Bool { featureIndex == 0xFF || featureIndex == 0x8F }

    /// For an error reply: the feature index of the request that failed. Error replies
    /// put it where other reports have their function and software ID (byte 3).
    var failedFeatureIndex: UInt8 { function << 4 | softwareID }

    /// REPROG_CONTROLS_V4 notification 0: the diverted controls held now (up to 4)
    var heldControls: Set<UInt16> {
        var held: Set<UInt16> = []
        for i in stride(from: 0, to: 8, by: 2) {
            let cid = UInt16(params[i]) << 8 | UInt16(params[i + 1])
            if cid != 0 { held.insert(cid) }
        }
        return held
    }

    /// REPROG_CONTROLS_V4 notification 1: movement while a rawXY-diverted control is held
    var rawXY: (dx: Int, dy: Int) {
        (
            Int(Int16(bitPattern: UInt16(params[0]) << 8 | UInt16(params[1]))),
            Int(Int16(bitPattern: UInt16(params[2]) << 8 | UInt16(params[3])))
        )
    }
}

/// Reading a mouse's battery level with HID++ 2.0
enum HIDPPBattery {
    static let deviceNameType: UInt16 = 0x0005  // DEVICE_NAME_TYPE: function 2 gets the type
    static let unifiedBattery: UInt16 = 0x1004  // UNIFIED_BATTERY: function 1 gets the status
    static let batteryStatus: UInt16 = 0x1000  // BATTERY_STATUS (older mice): function 0

    /// DEVICE_NAME_TYPE's types for a mouse, trackpad or trackball (not a keyboard
    /// on the same receiver)
    static func isPointingDevice(type: UInt8) -> Bool { (3...5).contains(type) }

    /// Both battery features start their reply with the level in percent. 0 means the
    /// device doesn't know.
    static func percent(_ params: [UInt8]) -> Int? {
        guard let p = params.first, (1...100).contains(p) else { return nil }
        return Int(p)
    }
}

/// HID++ 1.0, which Logitech receivers speak at device index 0xFF in short reports:
/// their registers, and the notification sent when a paired device connects.
enum ReceiverHIDPP {
    static let index: UInt8 = 0xFF
    static let setRegister: UInt8 = 0x80
    static let getRegister: UInt8 = 0x81
    static let errorSubID: UInt8 = 0x8F
    static let connectionSubID: UInt8 = 0x41
    /// Register 0x00: which notifications the receiver sends (3 bytes of flags)
    static let notificationsRegister: UInt8 = 0x00
    /// Its flag for 0x41 (a paired device connected or lost its link)
    static let wirelessNotifications: UInt32 = 0x00_01_00

    /// A short report that reads (getRegister) or writes (setRegister) a register
    static func request(_ subID: UInt8, register: UInt8, value: [UInt8] = [0, 0, 0]) -> [UInt8] {
        [HIDPPReport.shortID, index, subID, register] + (Array(value.prefix(3)) + [0, 0, 0]).prefix(3)
    }

    enum Reply: Equatable {
        case value([UInt8])  // the register's 3 bytes (zeros for a write)
        case error
    }

    /// The reply to request(subID, register:), or nil if `bytes` is something else
    static func reply(_ bytes: [UInt8], to subID: UInt8, register: UInt8) -> Reply? {
        guard bytes.count >= 7, bytes[0] == HIDPPReport.shortID || bytes[0] == HIDPPReport.longID,
            bytes[1] == index
        else { return nil }
        if bytes[2] == subID && bytes[3] == register { return .value(Array(bytes[4..<7])) }
        if bytes[2] == errorSubID && bytes[3] == subID && bytes[4] == register { return .error }
        return nil
    }

    static func flags(_ value: [UInt8]) -> UInt32 {
        value.prefix(3).reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func bytes(_ flags: UInt32) -> [UInt8] {
        [UInt8(flags >> 16 & 0xFF), UInt8(flags >> 8 & 0xFF), UInt8(flags & 0xFF)]
    }

    /// Notification 0x41 for the device in slot 1-6: connected, or its link was lost
    /// (bit 6 of byte 4 set)
    static func connection(_ bytes: [UInt8]) -> (slot: UInt8, connected: Bool)? {
        guard bytes.count >= 7, bytes[0] == HIDPPReport.shortID, bytes[2] == connectionSubID,
            (1...6).contains(bytes[1])
        else { return nil }
        return (bytes[1], bytes[4] & 0x40 == 0)
    }
}
