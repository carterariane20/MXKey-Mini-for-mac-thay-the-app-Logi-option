import Foundation
import Testing
@testable import FKeysKit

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

private func freshDefaults() -> UserDefaults {
    let suite = "FKeysTests-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    return d
}

@Test func storeSaveLoadAndCorrupt() {
    let d = freshDefaults()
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
    #expect(map.shouldDivert(cid: 259) == false)
    #expect(map.shouldDivert(cid: 226) == true)
    map.set(.firmwareDefault, for: 226)
    #expect(map.shouldDivert(cid: 226) == false)
    map.set(.dictation, for: 264)
    #expect(map.shouldDivert(cid: 264) == true)
    map.set(.mute, for: 259)
    #expect(map.shouldDivert(cid: 259) == true)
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
}
