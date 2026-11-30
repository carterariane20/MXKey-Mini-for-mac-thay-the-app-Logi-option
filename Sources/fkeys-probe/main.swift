// fkeys-probe: inspects the MX Keys Mini over HID++ 2.0.
//   fkeys-probe                         features, controls, battery, backlight
//   fkeys-probe --listen <s> [cid,...]  divert keys, print DOWN/UP, un-divert on exit
//   fkeys-probe --backlight <0-7>       set the backlight level and read it back
import Foundation
import FKeysKit
import FKeysHID

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func hexList(_ bytes: [UInt8]) -> String { bytes.map(hex2).joined(separator: " ") }

let arguments = Array(CommandLine.arguments.dropFirst())
let device = HIDPPDevice()
device.start()

let connectDeadline = Date().addingTimeInterval(5)
while !device.isConnected, Date() < connectDeadline {
    try await Task.sleep(for: .milliseconds(50))
}
guard device.isConnected else {
    if let code = device.lastOpenError {
        fail("IOHIDDeviceOpen: \(ioReturnString(code)); Input Monitoring: \(HIDPPDevice.inputMonitoringAccess())")
    }
    fail("MX Keys Mini (046D:B36A, HID++ collection 0xFF43/0x0202) not found")
}

func describe(_ info: ControlInfo) -> String {
    let label = MXKeysMini.keys.first { $0.cid == info.cid }.map { " [\($0.label.isEmpty ? $0.symbol : $0.label)]" } ?? ""
    return "cid \(info.cid) (0x\(hex4(info.cid)))\(label) tid \(info.tid) (0x\(hex4(info.tid))) pos \(info.position) group \(info.group) gmask 0x\(hex2(info.groupMask)) flags 0x\(hex4(info.flags)) \(info.flagNames.joined(separator: ","))"
}

@MainActor func probe() async throws {
    let version = try await device.protocolVersion()
    print("HID++ protocol \(version.major).\(version.minor)")

    print("\nFeatures:")
    for (index, entry) in try await device.allFeatures() {
        let name = HIDPPFeature.name(entry.featureID) ?? "?"
        let type = entry.typeNames.isEmpty ? "" : " [\(entry.typeNames.joined(separator: ","))]"
        print("  [\(String(format: "%2d", index))] 0x\(hex4(entry.featureID)) \(name) v\(entry.version)\(type)")
    }

    print("\nReprog controls (0x1B04):")
    let reprog = ReprogControls(device: device)
    for info in try await reprog.listControls() {
        let reporting = try await reprog.reporting(cid: info.cid)
        let state = "reporting flags 0x\(hex2(reporting.flags)) remap \(reporting.remap)"
        print("  \(describe(info)) | \(state)")
    }

    print("\nBattery:")
    do {
        let caps = try await device.request(feature: HIDPPFeature.unifiedBattery, function: 0)
        print("  0x1004 getCapabilities raw: \(hexList(Array(caps.prefix(4))))")
        let status = try await device.request(feature: HIDPPFeature.unifiedBattery, function: 1)
        print("  0x1004 getStatus raw: \(hexList(Array(status.prefix(4))))")
    } catch {
        print("  0x1004: \(error)")
    }
    let battery = try await device.battery()
    print("  \(battery.percent)% charging=\(battery.isCharging) state=\(battery.state) (feature 0x\(hex4(battery.feature)))")

    print("\nBacklight (0x1982):")
    try await printBacklight()

    print("\nFn inversion (read only):")
    for feature: UInt16 in [0x40A0, 0x40A2, 0x40A3] {
        let name = HIDPPFeature.name(feature) ?? "?"
        do {
            // 0x40A3 (K375s) takes a 0xFF host prefix like Solaar does; the others take no params.
            let params: [UInt8] = feature == 0x40A3 ? [0xFF] : []
            let reply = try await device.request(feature: feature, function: 0, params: params)
            print("  0x\(hex4(feature)) \(name): present, fn0 raw \(hexList(Array(reply.prefix(4)))) (layout unverified; K375s: byte1 likely fn-inversion state)")
        } catch HIDPPDeviceError.featureNotSupported {
            print("  0x\(hex4(feature)) \(name): not present")
        }
    }
}

/// Raw and decoded getBacklightConfig / getBacklightInfo; returns the raw config.
@MainActor @discardableResult func printBacklight() async throws -> [UInt8] {
    let configRaw = try await device.request(feature: HIDPPFeature.backlight2, function: 0)
    let infoRaw = try await device.request(feature: HIDPPFeature.backlight2, function: 2)
    print("  getBacklightConfig raw: \(hexList(configRaw))")
    print("  getBacklightInfo raw:   \(hexList(infoRaw))")
    guard let config = BacklightConfig(params: configRaw), let info = BacklightInfo(params: infoRaw) else {
        throw HIDPPDeviceError.badResponse("backlight")
    }
    let optionBits = (0..<8).filter { config.options & (1 << $0) != 0 }.map(String.init).joined(separator: ",")
    let seconds = config.durations.map { "\(Int($0) * 5)s" }.joined(separator: " / ")
    print("  config: enabled \(config.enabled), options 0x\(hex2(config.options)) (bits \(optionBits); bits 3-4 mode = \(config.mode) \(config.modeName); pwrSave bit position unverified), supported 0x\(hex2(config.supported)), effects 0x\(hex4(config.effects)), level \(config.level)")
    print("  durations (hands out / hands in / powered / 4th): \(seconds)")
    print("  info: nbLevels \(info.levelCount), current level \(info.currentLevel), status 0x\(hex2(info.status)), effect \(info.effect)")
    return configRaw
}

@MainActor func setBacklight(_ level: UInt8) async throws {
    let info = try await device.backlightInfo()
    guard level < info.levelCount else { fail("level must be 0...\(Int(info.levelCount) - 1)") }
    print("before:")
    let config = try await device.backlightConfig()
    try await printBacklight()
    print("  setBacklightConfig params: \(hexList(config.setLevelRequest(level)))")
    try await device.setBacklightLevel(level)
    print("after:")
    try await printBacklight()
}

var interrupted = false

@MainActor func listen(seconds: Double, cids: [UInt16]) async throws {
    let reprog = ReprogControls(device: device)
    let start = Date()
    reprog.onKey = { cid, isDown in
        let label = MXKeysMini.keys.first { $0.cid == cid }?.label ?? ""
        print(String(format: "[%7.3fs] ", Date().timeIntervalSince(start)) + "\(isDown ? "DOWN" : "UP  ") \(cid) \(label)")
    }
    let controls = try await reprog.listControls()
    // Original divert state: Options+ may already divert some keys; leave those as they were.
    var diverted: [(cid: UInt16, wasDiverted: Bool, remap: UInt16)] = []
    for cid in cids {
        guard let info = controls.first(where: { $0.cid == cid }) else { print("cid \(cid): not on this device"); continue }
        guard info.isDivertable else { print("cid \(cid): not divertable"); continue }
        let before = try await reprog.reporting(cid: cid)
        try await reprog.setDivert(cid: cid, on: true, remap: before.remap)
        let after = try await reprog.reporting(cid: cid)
        print("cid \(cid): divert on (flags 0x\(hex2(before.flags)) -> 0x\(hex2(after.flags)))")
        diverted.append((cid, before.isDiverted, before.remap))
    }

    signal(SIGINT, SIG_IGN)
    let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    sigint.setEventHandler { MainActor.assumeIsolated { interrupted = true } }
    sigint.resume()
    print("listening \(seconds)s, press diverted keys (Ctrl-C to stop)")
    let end = Date().addingTimeInterval(seconds)
    while Date() < end, !interrupted, device.isConnected {
        try await Task.sleep(for: .milliseconds(50))
    }
    sigint.cancel()

    for (cid, wasDiverted, remap) in diverted {
        try await reprog.setDivert(cid: cid, on: wasDiverted, remap: remap)
        let after = try await reprog.reporting(cid: cid)
        let action = wasDiverted ? "restored to diverted (was diverted before, e.g. by Options+)" : "divert off"
        print("cid \(cid): \(action), reporting flags 0x\(hex2(after.flags)) diverted=\(after.isDiverted) remap \(after.remap)")
    }
}

do {
    switch arguments.first {
    case nil:
        try await probe()
    case "--backlight":
        guard arguments.count == 2, let level = UInt8(arguments[1]) else { fail("usage: --backlight <0-7>") }
        try await setBacklight(level)
    case "--listen":
        guard arguments.count >= 2, let seconds = Double(arguments[1]) else { fail("usage: --listen <seconds> [cid,cid,...]") }
        let cids = arguments.count > 2
            ? arguments[2].split(separator: ",").compactMap { UInt16($0) }
            : [226, 227, 229, 231, 232, 233, 259, 264, 266, 284, 285]
        try await listen(seconds: seconds, cids: cids)
    default:
        fail("usage: fkeys-probe [--listen <seconds> [cid,...]] [--backlight <0-7>]")
    }
} catch {
    device.stop()
    fail("\(error)")
}
device.stop()
