// HID++ 2.0 packet encoding and payload parsers. Pure: no IOKit, fully testable.

/// Namespace for HID++ 2.0 constants and helpers.
public enum HIDPP {
    public static let shortReportID: UInt8 = 0x10
    public static let longReportID: UInt8 = 0x11
    /// Long report length including the report ID byte.
    public static let longReportLength = 20
    /// Device index of a device connected directly (Bluetooth / USB cable), not via a receiver.
    public static let directDeviceIndex: UInt8 = 0xFF
    /// Software IDs (1...15), one per process so each matches only its own replies.
    public static let appSoftwareID: UInt8 = 0x0B
    public static let probeSoftwareID: UInt8 = 0x0A
    /// Feature index that marks a HID++ 2.0 error response.
    public static let errorFeatureIndex: UInt8 = 0xFF
    /// Vendor collection that carries HID++ over Bluetooth LE.
    public static let usagePage = 0xFF43
    public static let usage = 0x0202

    /// Reads a big-endian UInt16 at `offset`, 0 when out of range.
    static func be16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    static func le16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset + 1]) << 8 | UInt16(bytes[offset])
    }

    static func bigEndian(_ value: UInt16) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xFF)] }
}

/// One HID++ 2.0 report: [reportID, deviceIndex, featureIndex, function<<4 | swId, params...].
public struct HIDPPMessage: Equatable, Sendable, CustomStringConvertible {
    public var reportID: UInt8
    public var deviceIndex: UInt8
    public var featureIndex: UInt8
    public var function: UInt8
    public var softwareID: UInt8
    public var params: [UInt8]

    public init(reportID: UInt8 = HIDPP.longReportID, deviceIndex: UInt8 = HIDPP.directDeviceIndex,
                featureIndex: UInt8, function: UInt8, softwareID: UInt8, params: [UInt8] = []) {
        self.reportID = reportID
        self.deviceIndex = deviceIndex
        self.featureIndex = featureIndex
        self.function = function
        self.softwareID = softwareID
        self.params = params
    }

    /// Parses a raw report (including the report ID byte). Nil if it is not HID++.
    public init?(bytes: [UInt8]) {
        guard bytes.count >= 4, bytes[0] == HIDPP.longReportID || bytes[0] == HIDPP.shortReportID else { return nil }
        reportID = bytes[0]
        deviceIndex = bytes[1]
        featureIndex = bytes[2]
        function = bytes[3] >> 4
        softwareID = bytes[3] & 0x0F
        params = Array(bytes[4...])
    }

    /// Long report bytes, params zero-padded to 20 bytes total.
    public func encoded() -> [UInt8] {
        let length = reportID == HIDPP.shortReportID ? 7 : HIDPP.longReportLength
        var bytes = [reportID, deviceIndex, featureIndex, (function << 4) | (softwareID & 0x0F)] + params
        if bytes.count < length { bytes += [UInt8](repeating: 0, count: length - bytes.count) }
        return Array(bytes.prefix(length))
    }

    /// True for a notification the device sent on its own (software ID 0).
    public var isNotification: Bool { softwareID == 0 && featureIndex != HIDPP.errorFeatureIndex }

    /// HID++ 2.0 error: [0x11, dev, 0xFF, featureIndex, function<<4|swId, errorCode].
    /// Byte 3 (parsed as function/softwareID) holds the failed request's feature index.
    public var error: HIDPPErrorResponse? {
        guard featureIndex == HIDPP.errorFeatureIndex, params.count >= 2 else { return nil }
        return HIDPPErrorResponse(featureIndex: function << 4 | softwareID, function: params[0] >> 4,
                                  softwareID: params[0] & 0x0F, code: HIDPPErrorCode(rawValue: params[1]))
    }

    /// True if this message answers a request sent with these values.
    public func answers(featureIndex: UInt8, function: UInt8, softwareID: UInt8) -> Bool {
        if let error {
            return error.featureIndex == featureIndex && error.function == function && error.softwareID == softwareID
        }
        return self.featureIndex == featureIndex && self.function == function && self.softwareID == softwareID
    }

    public var description: String {
        encoded().map { hex2($0) }.joined(separator: " ")
    }
}

public struct HIDPPErrorResponse: Equatable, Sendable {
    public var featureIndex: UInt8
    public var function: UInt8
    public var softwareID: UInt8
    public var code: HIDPPErrorCode
}

/// HID++ 2.0 error codes.
public struct HIDPPErrorCode: RawRepresentable, Equatable, Sendable, CustomStringConvertible {
    public var rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let unknown = Self(rawValue: 1)
    public static let invalidArgument = Self(rawValue: 2)
    public static let outOfRange = Self(rawValue: 3)
    public static let hardwareError = Self(rawValue: 4)
    public static let logitechInternal = Self(rawValue: 5)
    public static let invalidFeatureIndex = Self(rawValue: 6)
    public static let invalidFunction = Self(rawValue: 7)
    public static let busy = Self(rawValue: 8)
    public static let unsupported = Self(rawValue: 9)

    public var description: String {
        let names = ["noError", "unknown", "invalidArgument", "outOfRange", "hardwareError", "logitechInternal",
                     "invalidFeatureIndex", "invalidFunction", "busy", "unsupported"]
        let name = Int(rawValue) < names.count ? names[Int(rawValue)] : "error"
        return "\(name) (0x\(hex2(rawValue)))"
    }
}

// MARK: - Features

public enum HIDPPFeature {
    public static let root: UInt16 = 0x0000
    public static let featureSet: UInt16 = 0x0001
    public static let batteryStatus: UInt16 = 0x1000
    public static let unifiedBattery: UInt16 = 0x1004
    public static let backlight2: UInt16 = 0x1982
    public static let reprogControlsV4: UInt16 = 0x1B04
    public static let wirelessDeviceStatus: UInt16 = 0x1D4B
    public static let fnInversionK375s: UInt16 = 0x40A3

    /// Names from Solaar's feature list, for display only.
    public static func name(_ id: UInt16) -> String? {
        names[id]
    }

    static let names: [UInt16: String] = [
        0x0000: "ROOT", 0x0001: "FEATURE_SET", 0x0002: "FEATURE_INFO", 0x0003: "DEVICE_FW_VERSION",
        0x0004: "DEVICE_UNIT_ID", 0x0005: "DEVICE_NAME", 0x0006: "DEVICE_GROUPS", 0x0007: "DEVICE_FRIENDLY_NAME",
        0x0008: "KEEP_ALIVE", 0x0020: "CONFIG_CHANGE", 0x0021: "CRYPTO_ID", 0x0080: "TARGET_SOFTWARE",
        0x0081: "WIRELESS_SIGNAL_STRENGTH", 0x00C0: "DFUCONTROL_LEGACY", 0x00C1: "DFUCONTROL_UNSIGNED",
        0x00C2: "DFUCONTROL_SIGNED", 0x00C3: "DFUCONTROL", 0x00D0: "DFU",
        0x1000: "BATTERY_STATUS", 0x1001: "BATTERY_VOLTAGE", 0x1004: "UNIFIED_BATTERY", 0x1010: "CHARGING_CONTROL",
        0x1300: "LED_CONTROL", 0x1500: "FORCE_PAIRING", 0x1801: "MANUFACTURING_MODE", 0x1802: "DEVICE_RESET",
        0x1803: "GPIO_ACCESS", 0x1805: "OOBSTATE", 0x1806: "CONFIG_DEVICE_PROPS", 0x1813: "OSDETECTION?",
        0x1814: "CHANGE_HOST", 0x1815: "HOSTS_INFO", 0x1816: "BLE_PRO_PREPAIRING", 0x1817: "LIGHTSPEED_PREPAIRING",
        0x1830: "POWER_MODES", 0x1890: "RF_TEST", 0x1891: "RF_TEST_BLE", 0x18A1: "LED_TEST", 0x18B0: "MONITOR_MODE",
        0x1981: "BACKLIGHT", 0x1982: "BACKLIGHT2", 0x1983: "BACKLIGHT3", 0x1990: "ILLUMINATION",
        0x1A00: "PRESENTER_CONTROL", 0x1A01: "SENSOR_3D", 0x1B00: "REPROG_CONTROLS", 0x1B01: "REPROG_CONTROLS_V2",
        0x1B02: "REPROG_CONTROLS_V2_2", 0x1B03: "REPROG_CONTROLS_V3", 0x1B04: "REPROG_CONTROLS_V4",
        0x1B10: "CONTROL_LIST", 0x1BC0: "REPORT_HID_USAGE", 0x1C00: "PERSISTENT_REMAPPABLE_ACTION",
        0x1D4B: "WIRELESS_DEVICE_STATUS", 0x1DF0: "REMAINING_PAIRING", 0x1DF3: "FIRMWARE_UPDATE?",
        0x1E00: "ENABLE_HIDDEN_FEATURES", 0x1E01: "MANAGE_DEACTIVATABLE_FEATURES",
        0x1E02: "MANAGE_DEACTIVATABLE_FEATURES_AUTH", 0x1E22: "SPI_DIRECT_ACCESS", 0x1EB0: "TDE_ACCESS",
        0x1F1F: "FIRMWARE_PROPERTIES", 0x1F20: "ADC_MEASUREMENT",
        0x40A0: "FN_INVERSION", 0x40A2: "NEW_FN_INVERSION", 0x40A3: "K375S_FN_INVERSION", 0x4100: "ENCRYPTION",
        0x4220: "LOCK_KEY_STATE", 0x4301: "SOLAR_DUMP", 0x4520: "KEYBOARD_LAYOUT", 0x4521: "KEYBOARD_DISABLE_KEYS",
        0x4522: "KEYBOARD_DISABLE_BY_USAGE", 0x4530: "DUALPLATFORM", 0x4531: "MULTIPLATFORM",
        0x4540: "KEYBOARD_INTERNATIONAL_LAYOUTS", 0x4600: "CROWN",
    ]
}

/// Root (0x0000) fn0 getFeature response.
public struct FeatureLookup: Equatable, Sendable {
    public var index: UInt8
    public var type: UInt8
    public var version: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 3 else { return nil }
        index = params[0]; type = params[1]; version = params[2]
    }

    public static func request(feature: UInt16) -> [UInt8] { HIDPP.bigEndian(feature) }
}

/// FeatureSet (0x0001) fn1 getFeatureID response.
public struct FeatureSetEntry: Equatable, Sendable {
    public var featureID: UInt16
    public var type: UInt8
    public var version: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 4 else { return nil }
        featureID = HIDPP.be16(params, 0); type = params[2]; version = params[3]
    }

    /// Type bits: 0x80 obsolete, 0x40 hidden (SW), 0x20 engineering.
    public var typeNames: [String] {
        var names: [String] = []
        if type & 0x80 != 0 { names.append("obsolete") }
        if type & 0x40 != 0 { names.append("hidden") }
        if type & 0x20 != 0 { names.append("engineering") }
        return names
    }
}

/// Root fn1 ping: request [0, 0, ping], response [major, minor, ping].
public struct ProtocolVersion: Equatable, Sendable {
    public var major: UInt8
    public var minor: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 2 else { return nil }
        major = params[0]; minor = params[1]
    }
}

// MARK: - REPROG_CONTROLS_V4 (0x1B04)

/// getCidInfo (fn1) response: cid(2) tid(2) flags1 pos group gmask flags2.
public struct ControlInfo: Equatable, Sendable {
    public var cid: UInt16
    public var tid: UInt16
    /// flags1 | flags2 << 8.
    public var flags: UInt16
    public var position: UInt8
    public var group: UInt8
    public var groupMask: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 9 else { return nil }
        cid = HIDPP.be16(params, 0)
        tid = HIDPP.be16(params, 2)
        flags = UInt16(params[4]) | UInt16(params[8]) << 8
        position = params[5]
        group = params[6]
        groupMask = params[7]
    }

    public init(cid: UInt16, tid: UInt16, flags: UInt16, position: UInt8 = 0, group: UInt8 = 0, groupMask: UInt8 = 0) {
        self.cid = cid; self.tid = tid; self.flags = flags
        self.position = position; self.group = group; self.groupMask = groupMask
    }

    public static let mouse: UInt16 = 0x01
    public static let isFn: UInt16 = 0x02
    public static let nonstandard: UInt16 = 0x04
    public static let fnSensitive: UInt16 = 0x08
    public static let reprogrammable: UInt16 = 0x10
    public static let divertable: UInt16 = 0x20
    public static let persistentlyDivertable: UInt16 = 0x40
    public static let virtual: UInt16 = 0x80
    public static let rawXY: UInt16 = 0x100
    public static let forceRawXY: UInt16 = 0x200
    public static let analyticsKeyEvents: UInt16 = 0x400
    public static let rawWheel: UInt16 = 0x800

    public var isDivertable: Bool { flags & Self.divertable != 0 }

    public var flagNames: [String] {
        let all: [(UInt16, String)] = [
            (Self.mouse, "mse"), (Self.isFn, "is_fn"), (Self.nonstandard, "nonstandard"),
            (Self.fnSensitive, "fn_sensitive"), (Self.reprogrammable, "reprogrammable"),
            (Self.divertable, "divertable"), (Self.persistentlyDivertable, "persistently_divertable"),
            (Self.virtual, "virtual"), (Self.rawXY, "raw_xy"), (Self.forceRawXY, "force_raw_xy"),
            (Self.analyticsKeyEvents, "analytics_key_events"), (Self.rawWheel, "raw_wheel"),
        ]
        return all.filter { flags & $0.0 != 0 }.map(\.1)
    }
}

/// getCidReporting (fn2) / setCidReporting (fn3) payload: cid(2) flags remap(2) [flags2].
public struct ControlReporting: Equatable, Sendable {
    public var cid: UInt16
    public var flags: UInt8
    /// 0 or equal to cid means not remapped.
    public var remap: UInt16

    public init?(params: [UInt8]) {
        guard params.count >= 5 else { return nil }
        cid = HIDPP.be16(params, 0)
        flags = params[2]
        remap = HIDPP.be16(params, 3)
    }

    public static let diverted: UInt8 = 0x01
    public static let divertValid: UInt8 = 0x02
    public static let persistentlyDiverted: UInt8 = 0x04
    public static let persistValid: UInt8 = 0x08
    public static let rawXYDiverted: UInt8 = 0x10
    public static let rawXYValid: UInt8 = 0x20

    public var isDiverted: Bool { flags & Self.diverted != 0 }
    public var isPersistentlyDiverted: Bool { flags & Self.persistentlyDiverted != 0 }

    /// getCidReporting params.
    public static func getRequest(cid: UInt16) -> [UInt8] { HIDPP.bigEndian(cid) }

    /// setCidReporting params that set the temporary divert bit. The device stores `remap` as sent
    /// (0 reads back as 0); 0 and `cid` both mean not remapped.
    public static func setDivertRequest(cid: UInt16, divert: Bool, remap: UInt16 = 0) -> [UInt8] {
        HIDPP.bigEndian(cid) + [divertValid | (divert ? diverted : 0)] + HIDPP.bigEndian(remap)
    }
}

/// divertedButtonsEvent (fn0 notification of 0x1B04): up to 4 pressed CIDs, zero terminated.
public enum DivertedButtons {
    public static func pressed(params: [UInt8]) -> [UInt16] {
        var cids: [UInt16] = []
        var offset = 0
        while offset + 1 < params.count, cids.count < 4 {
            let cid = HIDPP.be16(params, offset)
            if cid == 0 { break }
            cids.append(cid)
            offset += 2
        }
        return cids
    }
}

/// Turns successive pressed-lists into per-CID down/up edges.
public struct DivertedKeyTracker: Sendable {
    public struct Edge: Equatable, Sendable {
        public var cid: UInt16
        public var isDown: Bool
        public init(cid: UInt16, isDown: Bool) { self.cid = cid; self.isDown = isDown }
    }

    public private(set) var pressed: [UInt16] = []

    public init() {}

    /// Ups for released keys first, then downs for new keys, in report order.
    public mutating func update(pressed now: [UInt16]) -> [Edge] {
        let ups = pressed.filter { !now.contains($0) }.map { Edge(cid: $0, isDown: false) }
        let downs = now.filter { !pressed.contains($0) }.map { Edge(cid: $0, isDown: true) }
        pressed = now
        return ups + downs
    }

    /// Releases everything (e.g. on disconnect).
    public mutating func reset() -> [Edge] { update(pressed: []) }
}

// MARK: - Battery

/// Battery state independent of the HID++ feature that reported it.
public struct BatteryStatus: Equatable, Sendable {
    public enum Charging: Equatable, Sendable {
        case discharging, charging, slowCharging, nearlyFull, full, error
    }

    public var percent: Int
    public var charging: Charging

    public init(percent: Int, charging: Charging) {
        self.percent = percent
        self.charging = charging
    }

    /// On external power (charging or already full).
    public var isCharging: Bool { charging != .discharging && charging != .error }

    /// Charging finished (0x1004 status 3, 0x1000 status 3).
    public var isFull: Bool { charging == .full }
}

/// UNIFIED_BATTERY (0x1004) getStatus (fn1) and battery event (fn0, swId 0):
/// soc%, level bits, charging status, external power.
public struct UnifiedBatteryStatus: Equatable, Sendable {
    /// 5...7 are charging errors.
    public enum Charging: UInt8, Sendable {
        case discharging = 0, charging = 1, nearlyFull = 2, full = 3, slowCharging = 4
    }

    public var percent: UInt8
    /// Bitmask: 0x01 critical, 0x02 low, 0x04 good, 0x08 full.
    public var level: UInt8
    public var chargingRaw: UInt8
    public var externalPower: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 3 else { return nil }
        percent = params[0]; level = params[1]; chargingRaw = params[2]
        externalPower = params.count > 3 ? params[3] : 0
    }

    public var charging: Charging? { Charging(rawValue: chargingRaw) }
    public var isCharging: Bool { charging == .charging || charging == .nearlyFull || charging == .slowCharging }

    public var batteryStatus: BatteryStatus {
        let charging: BatteryStatus.Charging = switch self.charging {
        case .discharging: .discharging
        case .charging: .charging
        case .nearlyFull: .nearlyFull
        case .full: .full
        case .slowCharging: .slowCharging
        case nil: .error
        }
        return BatteryStatus(percent: Int(percent), charging: charging)
    }

    public var levelName: String {
        if level & 0x08 != 0 { return "full" }
        if level & 0x04 != 0 { return "good" }
        if level & 0x02 != 0 { return "low" }
        if level & 0x01 != 0 { return "critical" }
        return "unknown"
    }
}

/// UNIFIED_BATTERY getCapabilities (fn0): supported levels bitmask, flags (0x01 rechargeable, 0x02 state of charge).
public struct UnifiedBatteryCapabilities: Equatable, Sendable {
    public var supportedLevels: UInt8
    public var flags: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 2 else { return nil }
        supportedLevels = params[0]; flags = params[1]
    }

    public var isRechargeable: Bool { flags & 0x01 != 0 }
    public var hasStateOfCharge: Bool { flags & 0x02 != 0 }
}

/// BATTERY_STATUS (0x1000) getBatteryLevelStatus (fn0): level%, next level%, status.
public struct BatteryLevelStatus: Equatable, Sendable {
    public var percent: UInt8
    public var nextPercent: UInt8
    /// 0 discharging, 1 recharging, 2 almost full, 3 full, 4 slow recharge, 5 invalid battery, 6 thermal error.
    public var status: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 3 else { return nil }
        percent = params[0]; nextPercent = params[1]; status = params[2]
    }

    public var isCharging: Bool { status == 1 || status == 2 || status == 4 }

    public var batteryStatus: BatteryStatus {
        let charging: BatteryStatus.Charging = switch status {
        case 0: .discharging
        case 1: .charging
        case 2: .nearlyFull
        case 3: .full
        case 4: .slowCharging
        default: .error
        }
        return BatteryStatus(percent: Int(percent), charging: charging)
    }
}

// MARK: - BACKLIGHT2 (0x1982)

/// getBacklightConfig (fn0): enabled, options, supported, effects(LE16), level, durations(4 x LE16).
/// setBacklightConfig (fn1, persists): enabled, options, effect (0xFF = keep), level, durations(4 x LE16).
/// Verified on the MX Keys Mini (v3). Durations must be written back exactly as read.
public struct BacklightConfig: Equatable, Sendable {
    public var enabled: UInt8
    public var options: UInt8
    public var supported: UInt8
    public var effects: UInt16
    public var level: UInt8
    /// Raw duration bytes (4 x LE16, 5 s units), passed back unchanged on write.
    public var durationBytes: [UInt8]

    public init?(params: [UInt8]) {
        guard params.count >= 14 else { return nil }
        enabled = params[0]
        options = params[1]
        supported = params[2]
        effects = HIDPP.le16(params, 3)
        level = params[5]
        durationBytes = Array(params[6..<14])
    }

    /// Options bits 3-4: 0 off?, 1 automatic, 2 temporary manual, 3 permanent manual.
    public var mode: UInt8 { (options >> 3) & 0x03 }

    public var modeName: String {
        switch mode {
        case 1: "automatic"
        case 2: "temporaryManual"
        case 3: "permanentManual"
        default: "mode0"
        }
    }

    /// Durations in 5 s units (hands out, hands in, powered, 4th unused here).
    public var durations: [UInt16] { stride(from: 0, to: 8, by: 2).map { HIDPP.le16(durationBytes, $0) } }

    public var isEnabled: Bool {
        get { enabled != 0 }
        set { enabled = newValue ? 1 : 0 }
    }

    /// Options bit 2 (supported bit 2 says the keyboard has it).
    public static let powerSaveBit: UInt8 = 0x04

    public var powerSave: Bool {
        get { options & Self.powerSaveBit != 0 }
        set { options = newValue ? options | Self.powerSaveBit : options & ~Self.powerSaveBit }
    }

    public static let litDurationRange = 5...1800

    /// Seconds the backlight stays on after the hands leave (first duration).
    public var litDurationSeconds: Int { Int(durations[0]) * 5 }

    /// Sets the hands-out duration (the first one) to `seconds` (5 s steps, 5 s...30 min).
    /// Hands in, powered and the 4th duration are written back as read.
    public mutating func setLitDuration(seconds: Int) {
        let clamped = min(max(seconds, Self.litDurationRange.lowerBound), Self.litDurationRange.upperBound)
        let units = UInt16((clamped + 2) / 5)
        durationBytes[0] = UInt8(units & 0xFF)
        durationBytes[1] = UInt8(units >> 8)
    }

    /// setBacklightConfig params for this config: mode forced to permanent manual (3),
    /// every other option bit and the durations exactly as read, effect 0xFF (unchanged).
    public func setRequest() -> [UInt8] {
        [enabled, (options & ~0x18) | (3 << 3), 0xFF, level] + durationBytes
    }
}

/// getBacklightInfo (fn2) and backlight-changed event (fn0, swId 0): level count, current level, status, effect.
public struct BacklightInfo: Equatable, Sendable {
    public var levelCount: UInt8
    public var currentLevel: UInt8
    public var status: UInt8
    public var effect: UInt8

    public init?(params: [UInt8]) {
        guard params.count >= 4 else { return nil }
        levelCount = params[0]; currentLevel = params[1]; status = params[2]; effect = params[3]
    }
}

// MARK: - K375S_FN_INVERSION (0x40A3)

/// fn0 getFnInversion([0xFF]) -> [host, inverted, ...]; fn1 setFnInversion([0xFF, inverted]).
/// `isInverted` true: the top row sends its media/special function, Fn + key sends F1...F12.
public struct FnInversionState: Equatable, Sendable {
    public var hostIndex: UInt8
    public var isInverted: Bool

    public init?(params: [UInt8]) {
        guard params.count >= 2 else { return nil }
        hostIndex = params[0]
        isInverted = params[1] & 0x01 != 0
    }

    /// 0xFF = the current host.
    public static let readRequest: [UInt8] = [0xFF]

    public static func setRequest(inverted: Bool) -> [UInt8] { [0xFF, inverted ? 1 : 0] }
}

// MARK: - Formatting

public func hex2(_ byte: UInt8) -> String {
    let digits = Array("0123456789ABCDEF")
    return String([digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]])
}

public func hex4(_ value: UInt16) -> String { hex2(UInt8(value >> 8)) + hex2(UInt8(value & 0xFF)) }
