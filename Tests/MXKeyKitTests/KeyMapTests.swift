import Foundation
import Testing
@testable import MXKeyKit

@Test func defaultsMatchTable() {
    for key in MXKeysMini.keys {
        #expect(KeyMap.defaults.action(for: key.cid) == key.defaultAction)
    }
    #expect(KeyMap.defaults.action(for: 9999) == .nothing)
}

@Test func setAndReset() {
    var map = KeyMap.defaults
    map.set(.mute, for: 226)
    #expect(map.action(for: 226) == .mute)
    map.resetToDefaults()
    #expect(map == .defaults)
}

private let sampleActions: [KeyAction] = [
    .backlightDown, .dictation, .firmwareDefault, .nothing,
    .functionKey(number: 5), .openApp(path: "/Applications/Safari.app"),
    .shortcut(keyCode: 7, modifiers: 0x1F0000),
]

@Test func jsonRoundTrip() throws {
    var map = KeyMap.defaults
    for (i, a) in sampleActions.enumerated() { map.set(a, for: UInt16(300 + i)) }
    let data = try JSONEncoder().encode(map)
    #expect(try JSONDecoder().decode(KeyMap.self, from: data) == map)
}

@Test func storeSaveLoadAndCorrupt() {
    // One fixed suite (only this test uses it), so runs do not pile up plists in ~/Library/Preferences.
    let suite = "com.huytam.mxkeymini.tests"
    let d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    defer { d.removePersistentDomain(forName: suite) }
    let store = KeyMapStore(defaults: d)
    #expect(store.load() == .defaults)
    var map = KeyMap.defaults
    map.set(.functionKey(number: 4), for: 226)
    store.save(map)
    #expect(store.load() == map)
    d.set(Data("not json".utf8), forKey: "keyMap.v1")
    #expect(store.load() == .defaults)
    d.set("string", forKey: "keyMap.v1")
    #expect(store.load() == .defaults)
}

@Test func shouldDivertRules() {
    var map = KeyMap.defaults
    #expect(map.shouldDivert(cid: 259, leavingNativeKeys: false) == false)
    #expect(map.shouldDivert(cid: 226, leavingNativeKeys: false) == true)
    #expect(map.shouldDivert(cid: 226) == false)  // passthrough: F4 dims natively
    map.set(.firmwareDefault, for: 226)
    #expect(map.shouldDivert(cid: 226, leavingNativeKeys: false) == false)
    map.set(.dictation, for: 264)
    #expect(map.shouldDivert(cid: 264) == true)
    map.set(.mute, for: 259)
    #expect(map.shouldDivert(cid: 259) == true)
    map.set(.backlightUp, for: 264)
    #expect(map.shouldDivert(cid: 264) == true)  // host-side stepping for a non-native key
}

@Test func holdRepeaterTiming() {
    var r = HoldRepeater()
    var fires: [Int] = []
    if r.keyDown(at: 0) { fires.append(0) }
    for t in stride(from: 10, through: 1400, by: 10) {
        for _ in 0..<r.tick(at: t) { fires.append(t) }
    }
    #expect(fires == [0, 1000, 1150, 1300])
    r.keyUp()
    #expect(r.tick(at: 5000) == 0)
    #expect(!r.isHeld)
}

@Test func holdRepeaterLateTickCatchesUp() {
    var r = HoldRepeater()
    _ = r.keyDown(at: 100)
    #expect(r.tick(at: 1099) == 0)
    #expect(r.tick(at: 1400) == 3)  // 1100, 1250, 1400
}

@Test func holdRepeaterReleaseBeforeDelayFiresOnce() {
    var r = HoldRepeater()
    var count = r.keyDown(at: 0) ? 1 : 0
    count += r.tick(at: 900)
    r.keyUp()
    count += r.tick(at: 2000)
    #expect(count == 1)
}

@Test func displayNames() {
    #expect(KeyAction.functionKey(number: 7).displayName == "Phím F7")
    #expect(KeyAction.openApp(path: "/Applications/Safari.app").displayName == "Mở app: Safari")
    #expect(KeyAction.shortcut(keyCode: 7, modifiers: 0x1F0000).displayName == "Phím tắt: ⌃⌥⇧⌘X")
    let all: [KeyAction] = KeyAction.builtInChoices + sampleActions
    for a in all { #expect(!a.displayName.isEmpty) }
    #expect(Set(KeyAction.builtInChoices.map(\.displayName)).count == KeyAction.builtInChoices.count)
    for key in MXKeysMini.keys { #expect(KeyAction.builtInChoices.contains(key.defaultAction)) }
    #expect(KeyAction.lockScreen.displayName == "Khóa màn hình")
}

@Test func moonKeyOffersSleepLockScreenNothing() {
    #expect(KeyAction.moonKeyChoices == [.sleep, .lockScreen, .nothing])
    #expect(KeyMap.defaults.action(for: MXKeysMini.moonCID) == .sleep)
    #expect(!KeyAction.builtInChoices.contains(.lockScreen))
    #expect(KeyMap.defaults.divertedCIDs().contains(MXKeysMini.moonCID))
    var map = KeyMap.defaults
    map.set(.lockScreen, for: MXKeysMini.moonCID)
    #expect(map.shouldDivert(cid: MXKeysMini.moonCID))
    #expect(map.shouldDivert(cid: MXKeysMini.moonCID, leavingNativeKeys: false))
    #expect(Set(KeyAction.moonKeyChoices.map(\.displayName)).count == 3)
}

@Test func savedMoonKeyActionOutsideChoicesLoadsAsSleep() throws {
    let suite = "MXKeyMiniMoonKeyTests"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = KeyMapStore(defaults: defaults)
    var saved = KeyMap.defaults
    saved.set(.functionKey(number: 3), for: MXKeysMini.moonCID)
    saved.set(.mute, for: 231)
    store.save(saved)
    let loaded = store.load()
    #expect(loaded.action(for: MXKeysMini.moonCID) == .sleep)
    #expect(loaded.action(for: 231) == .mute)
    // A valid choice is kept.
    saved.set(.lockScreen, for: MXKeysMini.moonCID)
    store.save(saved)
    #expect(store.load().action(for: MXKeysMini.moonCID) == .lockScreen)
}

@Test func defaultDivertSets() {
    // Passthrough (the shipped switch): only F7, F8, F9 and moon need MXKey Mini.
    #expect(KeyMap.defaults.divertedCIDs() == [264, 266, 284, 285])
    // Without passthrough: every key but F6.
    let all = KeyMap.defaults.divertedCIDs(leavingNativeKeys: false)
    #expect(all.count == 10 && !all.contains(f6DictationCID))
}

@Test func firmwareNativeSwitchLeavesOnlyMatchingKeys() {
    var map = KeyMap.defaults
    // Switch on: defaults equal to the firmware function stay with the keyboard.
    #expect(map.divertedCIDs(leavingNativeKeys: true) == [264, 266, 284, 285])
    // A different action on a native key still needs the divert.
    map.set(.volumeUp, for: 226)
    #expect(map.shouldDivert(cid: 226, leavingNativeKeys: true))
    // F7's default is not its firmware function: always diverted.
    #expect(map.shouldDivert(cid: 264, leavingNativeKeys: true))
    map.set(.firmwareDefault, for: 264)
    #expect(!map.shouldDivert(cid: 264, leavingNativeKeys: true))
    #expect(!map.shouldDivert(cid: 264, leavingNativeKeys: false))
}

@Test func divertChangesDiffOnlyChangedKeys() {
    let all = KeyMap.defaults.divertedCIDs(leavingNativeKeys: false)
    // Unknown device state: every key is written, in table order.
    let full = divertChanges(applied: [:], desired: all)
    #expect(full.count == MXKeysMini.keys.count)
    #expect(full.first == DivertChange(cid: 226, divert: true))
    #expect(full.contains(DivertChange(cid: 259, divert: false)))
    // Applied already matches: nothing to write.
    var applied: [UInt16: Bool] = [:]
    for c in full { applied[c.cid] = c.divert }
    #expect(divertChanges(applied: applied, desired: all).isEmpty)
    // One key set to firmware default: only that key is written.
    var map = KeyMap.defaults
    map.set(.firmwareDefault, for: 227)
    #expect(divertChanges(applied: applied, desired: map.divertedCIDs(leavingNativeKeys: false))
            == [DivertChange(cid: 227, divert: false)])
    // Passthrough from the same device state: the seven native keys are un-diverted.
    let native = divertChanges(applied: applied, desired: KeyMap.defaults.divertedCIDs())
    #expect(native.map(\.cid) == [226, 227, 229, 231, 232, 233])
    #expect(native.allSatisfy { !$0.divert })
}

@Test func failedDivertCheckDoesNotMeanDivertsLost() {
    #expect(divertsLost(probeDiverted: false))
    #expect(!divertsLost(probeDiverted: true))
    // Check failed (keyboard asleep / timeout): no full re-sync.
    #expect(!divertsLost(probeDiverted: nil))
}

@Test func holdRepeaterStopsAfterMaxDuration() {
    var r = HoldRepeater(initialDelay: 1000, interval: 150, maxDuration: 5000)
    var fires = r.keyDown(at: 0) ? 1 : 0
    for t in stride(from: 0, through: 20000, by: 25) { fires += r.tick(at: t) }
    // 1000, 1150, ..., 4900 = 27 repeats, then nothing more although no key-up came.
    #expect(fires == 1 + 27)
    #expect(!r.isHeld)
    #expect(r.tick(at: 30000) == 0)
    // A late tick does not burst past the cap.
    var late = HoldRepeater(initialDelay: 1000, interval: 150, maxDuration: 5000)
    _ = late.keyDown(at: 0)
    #expect(late.tick(at: 60000) == 27)
}

@Test func coalescerKeepsOneInFlightAndLatestPending() {
    var c = LatestValueCoalescer<Int>()
    #expect(c.submit(1) == 1)
    #expect(c.submit(2) == nil)
    #expect(c.submit(3) == nil)
    #expect(c.latest == 3)
    #expect(c.finish() == 3)
    #expect(c.latest == 3)
    #expect(c.finish() == nil)
    #expect(c.latest == nil)
    #expect(c.submit(4) == 4)
    c.reset()
    #expect(c.submit(5) == 5)
}

@Test func shortcutNameShowsOnlySetModifiers() {
    #expect(KeyAction.shortcut(keyCode: 0, modifiers: 0).displayName == "Phím tắt: A")
    #expect(KeyAction.shortcut(keyCode: 49, modifiers: 0x120000).displayName == "Phím tắt: ⇧⌘Space")
    #expect(KeyAction.shortcut(keyCode: 200, modifiers: 0x80000).displayName == "Phím tắt: ⌥#200")
}

@Test func coalescerResetDropsPending() {
    var c = LatestValueCoalescer<Int>()
    _ = c.submit(1)
    _ = c.submit(2)
    c.reset()
    #expect(c.latest == nil && c.inFlight == nil && c.pending == nil)
    #expect(c.finish() == nil)
}
