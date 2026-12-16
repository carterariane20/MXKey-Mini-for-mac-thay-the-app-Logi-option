import Testing
@testable import MXKeyKit

/// Pads params to a 20-byte long report, as the device sends them.
private func report(_ head: [UInt8]) -> [UInt8] { head + [UInt8](repeating: 0, count: 20 - head.count) }

@Test func encodesLongReportPaddedTo20Bytes() {
    let message = HIDPPMessage(featureIndex: 0, function: 0, softwareID: 0x0A, params: [0x1B, 0x04])
    #expect(message.encoded() == report([0x11, 0xFF, 0x00, 0x0A, 0x1B, 0x04]))
}

@Test func decodesResponseAndMatchesRequest() throws {
    // Root getFeature(0x1B04) on the MX Keys Mini: index 8, type 0, version 5.
    let message = try #require(HIDPPMessage(bytes: report([0x11, 0xFF, 0x00, 0x0A, 0x08, 0x00, 0x05])))
    #expect(message.featureIndex == 0 && message.function == 0 && message.softwareID == 0x0A)
    #expect(message.answers(featureIndex: 0, function: 0, softwareID: 0x0A))
    #expect(!message.answers(featureIndex: 0, function: 0, softwareID: 0x01))
    #expect(!message.isNotification)
    #expect(FeatureLookup(params: message.params) == FeatureLookup(params: [8, 0, 5]))
    #expect(FeatureLookup(params: message.params)?.index == 8)
}

@Test func rejectsNonHIDPPReports() {
    #expect(HIDPPMessage(bytes: [0x01, 0x00, 0x04, 0x00]) == nil)
    #expect(HIDPPMessage(bytes: [0x11, 0xFF]) == nil)
}

@Test func parsesErrorResponse() throws {
    // From the device: getCidInfo(index 99) on 0x1B04 (index 8, fn1, swId 0xA) -> invalidArgument.
    let message = try #require(HIDPPMessage(bytes: report([0x11, 0xFF, 0xFF, 0x08, 0x1A, 0x02])))
    let error = try #require(message.error)
    #expect(error.featureIndex == 8 && error.function == 1 && error.softwareID == 0x0A)
    #expect(error.code == .invalidArgument)
    #expect(message.answers(featureIndex: 8, function: 1, softwareID: 0x0A))
    #expect(!message.answers(featureIndex: 8, function: 1, softwareID: 0x01))
    // Root fn 0x0E -> invalidFunction.
    #expect(HIDPPMessage(bytes: report([0x11, 0xFF, 0xFF, 0x00, 0xEA, 0x07]))?.error?.code == .invalidFunction)
    #expect(!message.isNotification)
    #expect(HIDPPMessage(bytes: report([0x11, 0xFF, 0x08, 0x3A, 0x00, 0xE2]))?.error == nil)
}

@Test func parsesProtocolVersionAndFeatureSet() {
    #expect(ProtocolVersion(params: [0x04, 0x05, 0x5A]) == ProtocolVersion(params: [4, 5]))
    #expect(ProtocolVersion(params: [0x04, 0x05, 0x5A])?.major == 4)
    let reprog = FeatureSetEntry(params: [0x1B, 0x04, 0x00, 0x05])
    #expect(reprog?.featureID == 0x1B04 && reprog?.version == 5 && reprog?.typeNames == [])
    let reset = FeatureSetEntry(params: [0x18, 0x02, 0x60, 0x00])
    #expect(reset?.typeNames == ["hidden", "engineering"])
    #expect(HIDPPFeature.name(0x1982) == "BACKLIGHT2")
}

@Test func parsesControlInfoFromDevice() throws {
    // getCidInfo index 3 on the MX Keys Mini: F4 backlight down.
    let f4 = try #require(ControlInfo(params: [0x00, 0xE2, 0x00, 0xC1, 0x3A, 0x04, 0x00, 0x00, 0x04, 0, 0, 0]))
    #expect(f4.cid == 226 && f4.tid == 193 && f4.position == 4)
    #expect(f4.flags == 0x043A)
    #expect(f4.isDivertable)
    #expect(f4.flagNames == ["is_fn", "fn_sensitive", "reprogrammable", "divertable", "analytics_key_events"])
    // Volume up: nonstandard, no F-key position.
    let volumeUp = try #require(ControlInfo(params: [0x00, 0xE9, 0x00, 0x01, 0x34, 0x00, 0x00, 0x00, 0x04]))
    #expect(volumeUp.cid == 233 && volumeUp.tid == 1 && volumeUp.flags == 0x0434 && volumeUp.isDivertable)
    // cid 209 is an F-key but not divertable.
    #expect(ControlInfo(params: [0x00, 0xD1, 0x00, 0xAE, 0x0A, 0x01, 0x00, 0x00, 0x04])?.isDivertable == false)
    #expect(ControlInfo(params: [0x00, 0xE2]) == nil)
}

@Test func parsesAndBuildsCidReporting() throws {
    // getCidReporting(259) while Options+ diverts it.
    let reporting = try #require(ControlReporting(params: [0x01, 0x03, 0x01, 0x01, 0x03, 0x00]))
    #expect(reporting.cid == 259 && reporting.isDiverted && !reporting.isPersistentlyDiverted && reporting.remap == 259)
    #expect(ControlReporting(params: [0x00, 0xE2, 0x00, 0x00, 0xE2])?.isDiverted == false)
    #expect(ControlReporting.getRequest(cid: 285) == [0x01, 0x1D])
    #expect(ControlReporting.setDivertRequest(cid: 226, divert: true) == [0x00, 0xE2, 0x03, 0x00, 0x00])
    #expect(ControlReporting.setDivertRequest(cid: 285, divert: false) == [0x01, 0x1D, 0x02, 0x00, 0x00])
    #expect(ControlReporting.setDivertRequest(cid: 259, divert: true, remap: 259) == [0x01, 0x03, 0x03, 0x01, 0x03])
}

@Test func parsesDivertedButtonsEvent() throws {
    let message = try #require(HIDPPMessage(bytes: report([0x11, 0xFF, 0x08, 0x00, 0x00, 0xE2, 0x01, 0x1D])))
    #expect(message.isNotification)
    #expect(DivertedButtons.pressed(params: message.params) == [226, 285])
    #expect(DivertedButtons.pressed(params: report([0x11, 0xFF, 0x08, 0x00]).dropFirst(4).map { $0 }) == [])
    let five: [UInt8] = [0, 1, 0, 2, 0, 3, 0, 4, 0, 5]
    #expect(DivertedButtons.pressed(params: five) == [1, 2, 3, 4])
}

@Test func trackerDerivesDownAndUpEdges() {
    var tracker = DivertedKeyTracker()
    typealias Edge = DivertedKeyTracker.Edge
    #expect(tracker.update(pressed: [226]) == [Edge(cid: 226, isDown: true)])
    #expect(tracker.update(pressed: [226]) == [])
    #expect(tracker.update(pressed: [226, 233]) == [Edge(cid: 233, isDown: true)])
    #expect(tracker.update(pressed: [233]) == [Edge(cid: 226, isDown: false)])
    #expect(tracker.update(pressed: [285]) == [Edge(cid: 233, isDown: false), Edge(cid: 285, isDown: true)])
    #expect(tracker.update(pressed: []) == [Edge(cid: 285, isDown: false)])
    _ = tracker.update(pressed: [229, 231])
    #expect(tracker.reset() == [Edge(cid: 229, isDown: false), Edge(cid: 231, isDown: false)])
    #expect(tracker.pressed.isEmpty)
}

@Test func parsesBatteryFromDevice() throws {
    // UNIFIED_BATTERY getStatus: 35%, level good, discharging.
    let status = try #require(UnifiedBatteryStatus(params: [0x23, 0x04, 0x00, 0x00]))
    #expect(status.percent == 35 && status.levelName == "good" && status.charging == .discharging && !status.isCharging)
    #expect(UnifiedBatteryStatus(params: [0x64, 0x08, 0x03, 0x01])?.charging == .full)
    #expect(UnifiedBatteryStatus(params: [0x50, 0x04, 0x01, 0x01])?.isCharging == true)
    #expect(UnifiedBatteryStatus(params: [0x5F, 0x08, 0x02, 0x01])?.charging == .nearlyFull)
    #expect(UnifiedBatteryStatus(params: [0x10, 0x02, 0x05, 0x01])?.charging == nil)
    let caps = try #require(UnifiedBatteryCapabilities(params: [0x0F, 0x03]))
    #expect(caps.isRechargeable && caps.hasStateOfCharge)
    let legacy = try #require(BatteryLevelStatus(params: [0x32, 0x1E, 0x01]))
    #expect(legacy.percent == 50 && legacy.isCharging)
    #expect(status.batteryStatus == BatteryStatus(percent: 35, charging: .discharging))
    #expect(!status.batteryStatus.isCharging)
    #expect(UnifiedBatteryStatus(params: [0x64, 0x08, 0x03, 0x01])?.batteryStatus.isCharging == true)
    #expect(UnifiedBatteryStatus(params: [0x10, 0x02, 0x06, 0x01])?.batteryStatus.charging == .error)
    #expect(legacy.batteryStatus == BatteryStatus(percent: 50, charging: .charging))
    #expect(BatteryLevelStatus(params: [0x05, 0x00, 0x06])?.batteryStatus.isCharging == false)
}

@Test func parsesBacklightFromDevice() throws {
    // getBacklightConfig on the MX Keys Mini: enabled, permanent manual, level 1, durations 3/3/3.
    let raw: [UInt8] = [0x01, 0x1D, 0x3D, 0x01, 0x00, 0x01, 0x03, 0x00, 0x03, 0x00, 0x03, 0x00, 0, 0, 0, 0]
    let config = try #require(BacklightConfig(params: raw))
    #expect(config.enabled == 1 && config.mode == 3 && config.modeName == "permanentManual")
    #expect(config.supported == 0x3D && config.effects == 1 && config.level == 1)
    #expect(config.durations == [3, 3, 3, 0])
    // Unchanged config writes back as read (effect 0xFF = keep).
    #expect(config.setRequest() == [0x01, 0x1D, 0xFF, 0x01, 0x03, 0x00, 0x03, 0x00, 0x03, 0x00, 0x00, 0x00])
    // setBacklightConfig params verified on the device (level 3, read back as 3).
    var level3 = config
    level3.level = 3
    #expect(level3.setRequest() == [0x01, 0x1D, 0xFF, 0x03, 0x03, 0x00, 0x03, 0x00, 0x03, 0x00, 0x00, 0x00])
    // Durations are written back exactly as read.
    var custom = config
    custom.durationBytes = [0x0C, 0x00, 0x3C, 0x00, 0x2C, 0x01, 0x05, 0x00]
    #expect(Array(custom.setRequest().suffix(8)) == custom.durationBytes)
    // Other modes become permanent manual; unknown option bits 5-7 are kept.
    var automatic = config
    automatic.options = 0xED
    #expect(automatic.setRequest()[1] == 0xFD)
    let info = try #require(BacklightInfo(params: [0x08, 0x01, 0x05, 0x00, 0x03, 0x00, 0x06, 0x00, 0x3C, 0x00]))
    #expect(info.levelCount == 8 && info.currentLevel == 1 && info.status == 5 && info.effect == 0)
    #expect(BacklightConfig(params: [0x01, 0x1D]) == nil)
    #expect(BacklightInfo(params: [0x08]) == nil)
}

@Test func backlightPowerSaveEnabledAndDuration() throws {
    let raw: [UInt8] = [0x01, 0x1D, 0x3D, 0x01, 0x00, 0x01, 0x03, 0x00, 0x03, 0x00, 0x03, 0x00, 0, 0, 0, 0]
    var config = try #require(BacklightConfig(params: raw))
    #expect(config.powerSave && config.isEnabled && config.litDurationSeconds == 15)
    // Verified on the device: power save off writes options 0x19 and reads back 0x19.
    config.powerSave = false
    #expect(config.setRequest() == [0x01, 0x19, 0xFF, 0x01, 0x03, 0x00, 0x03, 0x00, 0x03, 0x00, 0x00, 0x00])
    config.powerSave = true
    #expect(config.options == 0x1D)
    config.isEnabled = false
    #expect(config.setRequest()[0] == 0x00)

    // Only the hands-out duration changes; hands in / powered / 4th are written back as read.
    var duration = try #require(BacklightConfig(params: raw))
    duration.durationBytes[6] = 0x07
    duration.setLitDuration(seconds: 30)
    #expect(duration.durationBytes == [0x06, 0x00, 0x03, 0x00, 0x03, 0x00, 0x07, 0x00])
    #expect(duration.litDurationSeconds == 30)
    duration.setLitDuration(seconds: 1)
    #expect(duration.durations.prefix(3) == [1, 3, 3])
    duration.setLitDuration(seconds: 3600)
    #expect(duration.durations.prefix(3) == [360, 3, 3] && duration.durationBytes[0...1] == [0x68, 0x01])
    duration.setLitDuration(seconds: 62)
    #expect(duration.litDurationSeconds == 60)
}

@Test func parsesFnInversionFromDevice() throws {
    // fn0 [0xFF] on the MX Keys Mini: host 0, inverted (media keys by default).
    let state = try #require(FnInversionState(params: [0x00, 0x01, 0x01, 0x01]))
    #expect(state.hostIndex == 0 && state.isInverted)
    // After fn1 [FF 00] the device read back 00 00 01 01.
    #expect(FnInversionState(params: [0x00, 0x00, 0x01, 0x01])?.isInverted == false)
    #expect(FnInversionState.readRequest == [0xFF])
    #expect(FnInversionState.setRequest(inverted: false) == [0xFF, 0x00])
    #expect(FnInversionState.setRequest(inverted: true) == [0xFF, 0x01])
    #expect(FnInversionState(params: [0x00]) == nil)
}

@Test func hexFormatting() {
    #expect(hex2(0x0A) == "0A")
    #expect(hex4(0x1B04) == "1B04")
}

@Test func batteryStatusMapsEveryChargingCode() {
    let expected: [BatteryStatus.Charging] = [.discharging, .charging, .nearlyFull, .full, .slowCharging, .error, .error, .error]
    for (code, charging) in expected.enumerated() {
        let raw = UInt8(code)
        #expect(UnifiedBatteryStatus(params: [40, 0x04, raw])?.batteryStatus == BatteryStatus(percent: 40, charging: charging))
        #expect(BatteryLevelStatus(params: [40, 0, raw])?.batteryStatus == BatteryStatus(percent: 40, charging: charging))
    }
}

@Test func divertedButtonsIgnoresTrailingOddByte() {
    #expect(DivertedButtons.pressed(params: []) == [])
    #expect(DivertedButtons.pressed(params: [0]) == [])
    #expect(DivertedButtons.pressed(params: [0, 1, 0]) == [1])
    #expect(DivertedButtons.pressed(params: [0, 1, 0, 0, 0, 2]) == [1])
}

@Test func typeNamesListsEveryFlagInOrder() {
    #expect(FeatureSetEntry(params: [0, 0, 0xE0, 0])?.typeNames == ["obsolete", "hidden", "engineering"])
}
