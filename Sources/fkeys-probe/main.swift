// fkeys-probe: inspects the MX Keys Mini over HID++ 2.0.
//   fkeys-probe                         features, controls, battery, backlight, fn inversion
//   fkeys-probe --listen <s> [cid,...]  divert keys, print DOWN/UP, restore diverts on exit
//   fkeys-probe --backlight <0-7>       set the backlight level and read it back
//   fkeys-probe --backlight-info        raw + decoded backlight config and info
//   fkeys-probe --battery               battery status
//   fkeys-probe --fnlock on|off|status  on: top row = F1...F12, off: top row = media keys
//   fkeys-probe --verify-writes         write level / power save / duration / fn lock, read back, restore exactly
//   fkeys-probe --events <s>            print every notification and getBacklightInfo every 5 s (read-only)
import Foundation
import FKeysKit
import FKeysHID

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func hexList(_ bytes: [UInt8]) -> String { bytes.map(hex2).joined(separator: " ") }

let usage = "usage: fkeys-probe [--listen <seconds> [cid,...]] [--backlight <0-7>] [--backlight-info] [--battery] [--fnlock on|off|status] [--verify-writes] [--events <seconds>]"
let arguments = Array(CommandLine.arguments.dropFirst())
let device = HIDPPDevice(softwareID: HIDPP.probeSoftwareID)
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
    try await printBattery()

    print("\nBacklight (0x1982):")
    try await printBacklight()

    print("\nFn inversion:")
    for feature: UInt16 in [0x40A0, 0x40A2] {
        do {
            let reply = try await device.request(feature: feature, function: 0)
            print("  0x\(hex4(feature)) \(HIDPPFeature.name(feature) ?? "?"): present, fn0 raw \(hexList(Array(reply.prefix(4))))")
        } catch HIDPPDeviceError.featureNotSupported {
            print("  0x\(hex4(feature)) \(HIDPPFeature.name(feature) ?? "?"): not present")
        }
    }
    try await printFnLock()
}

@MainActor func printBattery() async throws {
    do {
        let caps = try await device.request(feature: HIDPPFeature.unifiedBattery, function: 0)
        print("  0x1004 getCapabilities raw: \(hexList(Array(caps.prefix(4))))")
        let status = try await device.request(feature: HIDPPFeature.unifiedBattery, function: 1)
        print("  0x1004 getStatus raw: \(hexList(Array(status.prefix(4))))")
    } catch HIDPPDeviceError.featureNotSupported {
        print("  0x1004 not present")
    }
    let (battery, feature) = try await device.battery()
    print("  \(battery.percent)% \(battery.charging) isCharging=\(battery.isCharging) (feature 0x\(hex4(feature)))")
}

/// Raw and decoded getBacklightConfig / getBacklightInfo; returns the raw config.
@MainActor @discardableResult func printBacklight(_ indent: String = "  ") async throws -> [UInt8] {
    let configRaw = try await device.request(feature: HIDPPFeature.backlight2, function: 0)
    let infoRaw = try await device.request(feature: HIDPPFeature.backlight2, function: 2)
    print("\(indent)getBacklightConfig raw: \(hexList(configRaw))")
    print("\(indent)getBacklightInfo raw:   \(hexList(infoRaw))")
    guard let config = BacklightConfig(params: configRaw), let info = BacklightInfo(params: infoRaw) else {
        throw HIDPPDeviceError.badResponse("backlight")
    }
    let seconds = config.durations.map { "\(Int($0) * 5)s" }.joined(separator: " / ")
    print("\(indent)config: enabled \(config.enabled), options 0x\(hex2(config.options)) (mode \(config.mode) \(config.modeName), powerSave \(config.powerSave)), supported 0x\(hex2(config.supported)), effects 0x\(hex4(config.effects)), level \(config.level)")
    print("\(indent)durations (hands out / hands in / powered / 4th): \(seconds)")
    print("\(indent)info: nbLevels \(info.levelCount), current level \(info.currentLevel), status 0x\(hex2(info.status)), effect \(info.effect)")
    return configRaw
}

@MainActor @discardableResult func printFnLock() async throws -> FnInversionState? {
    do {
        let raw = try await device.request(feature: HIDPPFeature.fnInversionK375s, function: 0, params: FnInversionState.readRequest)
        guard let state = FnInversionState(params: raw) else { throw HIDPPDeviceError.badResponse("getFnInversion") }
        let meaning = state.isInverted ? "top row = media keys, Fn+key = F1...F12 (fn lock off)" : "top row = F1...F12 (fn lock on)"
        print("  0x40A3 K375S_FN_INVERSION fn0 raw \(hexList(Array(raw.prefix(4)))): inverted \(state.isInverted), \(meaning)")
        return state
    } catch HIDPPDeviceError.featureNotSupported {
        print("  0x40A3 K375S_FN_INVERSION: not present")
        return nil
    }
}

@MainActor func setBacklight(_ level: Int) async throws {
    let backlight = Backlight(device: device)
    try await backlight.info()
    guard (0..<backlight.levelCount).contains(level) else { fail("level must be 0...\(backlight.levelCount - 1)") }
    print("before:")
    try await printBacklight()
    var config = try await backlight.config()
    config.level = UInt8(level)
    print("  setBacklightConfig params: \(hexList(config.setRequest()))")
    try await backlight.setLevel(level)
    print("after:")
    try await printBacklight()
}

@MainActor func setFnLock(_ on: Bool) async throws {
    print("before:")
    try await printFnLock()
    try await FnLock(device: device).setInverted(!on)
    print("after:")
    try await printFnLock()
}

/// Each write: raw before, write, raw after, restore the original config exactly, compare raw.
@MainActor func verifyWrites() async throws {
    let backlight = Backlight(device: device)
    backlight.onLevelChanged = { level, count in print("    event: backlight level \(level) of \(count)") }
    try await backlight.info()
    let originalRaw = try await device.request(feature: HIDPPFeature.backlight2, function: 0)
    guard let original = BacklightConfig(params: originalRaw) else { throw HIDPPDeviceError.badResponse("backlight") }

    let steps: [(String, (inout BacklightConfig) -> Void)] = [
        ("level 3", { $0.level = 3 }),
        ("powerSave \(!original.powerSave)", { $0.powerSave = !original.powerSave }),
        ("lit duration 30 s", { $0.setLitDuration(seconds: 30) }),
        ("enabled \(!original.isEnabled)", { $0.isEnabled = !original.isEnabled }),
    ]
    var failures = 0
    for (name, change) in steps {
        print("\n[\(name)]")
        print("  before: \(hexList(originalRaw))")
        do {
            let written = try await backlight.modify(change)
            print("  wrote:  \(hexList(written.setRequest()))")
            try await Task.sleep(for: .milliseconds(200))
            print("  after:  \(hexList(try await device.request(feature: HIDPPFeature.backlight2, function: 0)))")
        } catch {
            failures += 1
            print("  write failed: \(error)")
        }
        try await device.writeBacklightConfig(original)
        try await Task.sleep(for: .milliseconds(200))
        let restored = try await device.request(feature: HIDPPFeature.backlight2, function: 0)
        let equal = restored == originalRaw
        if !equal { failures += 1 }
        print("  restored: \(hexList(restored)) \(equal ? "== original" : "!= ORIGINAL")")
    }

    print("\n[fn lock toggle]")
    let fnLock = FnLock(device: device)
    let fnRaw = try await device.request(feature: HIDPPFeature.fnInversionK375s, function: 0, params: FnInversionState.readRequest)
    guard let fnOriginal = FnInversionState(params: fnRaw) else { throw HIDPPDeviceError.badResponse("getFnInversion") }
    print("  before: \(hexList(Array(fnRaw.prefix(4))))")
    do {
        try await fnLock.setInverted(!fnOriginal.isInverted)
        let after = try await device.request(feature: HIDPPFeature.fnInversionK375s, function: 0, params: FnInversionState.readRequest)
        print("  wrote:  \(hexList(FnInversionState.setRequest(inverted: !fnOriginal.isInverted)))")
        print("  after:  \(hexList(Array(after.prefix(4))))")
    } catch {
        failures += 1
        print("  write failed: \(error)")
    }
    try await fnLock.setInverted(fnOriginal.isInverted)
    let fnRestored = try await device.request(feature: HIDPPFeature.fnInversionK375s, function: 0, params: FnInversionState.readRequest)
    let fnEqual = fnRestored == fnRaw
    if !fnEqual { failures += 1 }
    print("  restored: \(hexList(Array(fnRestored.prefix(4)))) \(fnEqual ? "== original" : "!= ORIGINAL")")
    if failures > 0 { throw HIDPPDeviceError.badResponse("\(failures) check(s) failed") }
}

/// Prints every unsolicited report with the feature it belongs to; polls getBacklightInfo every 5 s.
@MainActor func events(seconds: Double) async throws {
    var names: [UInt8: String] = [:]
    for (index, entry) in try await device.allFeatures() {
        names[index] = "0x\(hex4(entry.featureID)) \(HIDPPFeature.name(entry.featureID) ?? "?")"
    }
    let start = Date()
    func stamp() -> String { String(format: "[%7.3fs] ", Date().timeIntervalSince(start)) }
    device.addNotificationHandler { message in
        print(stamp() + "event \(names[message.featureIndex] ?? "index \(message.featureIndex)") fn \(message.function): \(hexList(message.params))")
    }
    print("listening \(seconds)s for notifications (read-only)")
    let end = Date().addingTimeInterval(seconds)
    var nextPoll = Date()
    while Date() < end, device.isConnected {
        if Date() >= nextPoll {
            let info = try await device.request(feature: HIDPPFeature.backlight2, function: 2)
            print(stamp() + "getBacklightInfo: \(hexList(Array(info.prefix(8))))")
            nextPoll = nextPoll.addingTimeInterval(5)
        }
        try? await Task.sleep(for: .milliseconds(50))
    }
}

var interrupted = false

@MainActor func listen(seconds: Double, cids: [UInt16]) async throws {
    // Signals first, so Ctrl-C / SIGTERM during setup still ends in the restore below.
    var signalSources: [any DispatchSourceSignal] = []
    for sig in [SIGINT, SIGTERM] {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { interrupted = true } }
        source.resume()
        signalSources.append(source)
    }
    defer { signalSources.forEach { $0.cancel() } }

    let reprog = ReprogControls(device: device)
    let start = Date()
    reprog.onKey = { cid, isDown in
        let label = MXKeysMini.keys.first { $0.cid == cid }?.label ?? ""
        print(String(format: "[%7.3fs] ", Date().timeIntervalSince(start)) + "\(isDown ? "DOWN" : "UP  ") \(cid) \(label)")
    }
    // Original divert state: another app may already divert some keys; leave those as they were.
    var originals: [ControlReporting] = []
    var setupError: (any Error)?
    do {
        let controls = try await reprog.listControls()
        for cid in cids where !interrupted {
            guard let info = controls.first(where: { $0.cid == cid }) else { print("cid \(cid): not on this device"); continue }
            guard info.isDivertable else { print("cid \(cid): not divertable"); continue }
            let before = try await reprog.reporting(cid: cid)
            originals.append(before)
            try await reprog.setDivert(cid: cid, on: true, remap: before.remap)
            let after = try await reprog.reporting(cid: cid)
            print("cid \(cid): divert on (flags 0x\(hex2(before.flags)) -> 0x\(hex2(after.flags)))")
        }
    } catch {
        setupError = error
        print("setup failed: \(error)")
    }

    if setupError == nil, !interrupted {
        print("listening \(seconds)s, press diverted keys (Ctrl-C to stop)")
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !interrupted, device.isConnected {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    var restoreFailures = 0
    for original in originals {
        do {
            try await reprog.setDivert(cid: original.cid, on: original.isDiverted, remap: original.remap)
            let after = try await reprog.reporting(cid: original.cid)
            let action = original.isDiverted ? "restored to diverted (was diverted before)" : "divert off"
            print("cid \(original.cid): \(action), reporting flags 0x\(hex2(after.flags)) diverted=\(after.isDiverted) remap \(after.remap)")
        } catch {
            restoreFailures += 1
            print("cid \(original.cid): RESTORE FAILED: \(error)")
        }
    }
    if let setupError { throw setupError }
    if restoreFailures > 0 { throw HIDPPDeviceError.badResponse("\(restoreFailures) CID(s) not restored") }
}

do {
    switch arguments.first {
    case nil:
        try await probe()
    case "--backlight":
        guard arguments.count == 2, let level = Int(arguments[1]) else { fail("usage: --backlight <0-7>") }
        try await setBacklight(level)
    case "--backlight-info":
        try await printBacklight()
    case "--battery":
        try await printBattery()
    case "--fnlock":
        switch arguments.dropFirst().first {
        case "on": try await setFnLock(true)
        case "off": try await setFnLock(false)
        case "status": try await printFnLock()
        default: fail("usage: --fnlock on|off|status")
        }
    case "--verify-writes":
        try await verifyWrites()
    case "--events":
        guard arguments.count == 2, let seconds = Double(arguments[1]) else { fail("usage: --events <seconds>") }
        try await events(seconds: seconds)
    case "--listen":
        guard arguments.count >= 2, let seconds = Double(arguments[1]) else { fail("usage: --listen <seconds> [cid,cid,...]") }
        let cids = arguments.count > 2
            ? arguments[2].split(separator: ",").compactMap { UInt16($0) }
            : [226, 227, 229, 231, 232, 233, 259, 264, 266, 284, 285]
        try await listen(seconds: seconds, cids: cids)
    default:
        fail(usage)
    }
} catch {
    device.stop()
    fail("\(error)")
}
device.stop()
