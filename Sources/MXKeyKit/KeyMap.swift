import Foundation

/// CID of F6; the firmware already sends Dictation for it.
public let f6DictationCID: UInt16 = 259

public struct KeyMap: Codable, Equatable, Sendable {
    public private(set) var actions: [UInt16: KeyAction]

    public static let defaults = KeyMap(actions: Dictionary(
        uniqueKeysWithValues: MXKeysMini.keys.map { ($0.cid, $0.defaultAction) }))

    public init(actions: [UInt16: KeyAction]) { self.actions = actions }

    /// Configured action, or the key's default (`.nothing` for an unknown CID).
    public func action(for cid: UInt16) -> KeyAction {
        actions[cid] ?? Self.defaults.actions[cid] ?? .nothing
    }

    public mutating func set(_ action: KeyAction, for cid: UInt16) { actions[cid] = action }

    public mutating func resetToDefaults() { self = .defaults }

    /// The moon key only offers `KeyAction.moonKeyChoices`: anything else saved by an older
    /// version falls back to `.sleep`.
    func sanitized() -> KeyMap {
        var map = self
        if let action = map.actions[MXKeysMini.moonCID], !KeyAction.moonKeyChoices.contains(action) {
            map.actions[MXKeysMini.moonCID] = .sleep
        }
        return map
    }

    /// What the firmware itself sends for a key when it is not diverted, where that equals one
    /// of our actions. F7/F8/F9/moon are left out: their firmware functions (emoji, snipping,
    /// mic mute, lock) are not actions MXKey Mini offers.
    public static let firmwareNativeActions: [UInt16: KeyAction] = [
        226: .backlightDown, 227: .backlightUp, 259: .dictation,
        229: .playPause, 231: .mute, 232: .volumeDown, 233: .volumeUp,
    ]

    /// Design switch: true leaves every key whose action equals its firmware function
    /// undiverted (the keyboard handles it); false does that only for F6 dictation.
    /// Confirmed on the keyboard: undiverted F4/F5 change the backlight natively (the keyboard
    /// keeps its own level and sends a 0x1982 event), F10-F12/vol+ reach macOS as media keys.
    public static let leavesFirmwareNativeKeysUndiverted = true

    /// Whether the keyboard must be told to divert this key to MXKey Mini.
    public func shouldDivert(cid: UInt16, leavingNativeKeys: Bool = KeyMap.leavesFirmwareNativeKeysUndiverted) -> Bool {
        let action = action(for: cid)
        if action == .firmwareDefault { return false }
        if let native = Self.firmwareNativeActions[cid], native == action,
           leavingNativeKeys || cid == f6DictationCID {
            return false
        }
        return true
    }

    /// CIDs of `MXKeysMini.keys` that must be diverted.
    public func divertedCIDs(leavingNativeKeys: Bool = KeyMap.leavesFirmwareNativeKeysUndiverted) -> Set<UInt16> {
        Set(MXKeysMini.keys.map(\.cid).filter { shouldDivert(cid: $0, leavingNativeKeys: leavingNativeKeys) })
    }
}

/// One setCidReporting write.
public struct DivertChange: Equatable, Sendable {
    public var cid: UInt16
    public var divert: Bool
    public init(cid: UInt16, divert: Bool) { self.cid = cid; self.divert = divert }
}

/// Divert writes that bring the keyboard from `applied` (what is known to be set on the
/// device; missing = unknown) to `desired`, for `keys` in order.
public func divertChanges(applied: [UInt16: Bool], desired: Set<UInt16>,
                          keys: [UInt16] = MXKeysMini.keys.map(\.cid)) -> [DivertChange] {
    keys.compactMap { cid in
        let want = desired.contains(cid)
        return applied[cid] == want ? nil : DivertChange(cid: cid, divert: want)
    }
}

/// Whether a divert check means the keyboard dropped its diverts. `probeDiverted` is nil when
/// the check failed (keyboard asleep, timeout, secure input): that proves nothing, and a full
/// re-sync then would fail on every key and report them all as not assignable.
public func divertsLost(probeDiverted: Bool?) -> Bool { probeDiverted == false }

/// At most one write in flight plus the latest pending value; older pending values are dropped.
public struct LatestValueCoalescer<Value: Equatable & Sendable>: Sendable {
    public private(set) var inFlight: Value?
    public private(set) var pending: Value?

    public init() {}

    /// The newest value submitted and not yet written.
    public var latest: Value? { pending ?? inFlight }

    /// Returns the value to write now, or nil when a write is in flight (the value waits).
    public mutating func submit(_ value: Value) -> Value? {
        if inFlight != nil {
            pending = value
            return nil
        }
        inFlight = value
        return value
    }

    /// The write in flight finished; returns the next value to write, if any.
    public mutating func finish() -> Value? {
        inFlight = nil
        guard let next = pending else { return nil }
        pending = nil
        inFlight = next
        return next
    }

    /// Drops everything (e.g. after a failed write).
    public mutating func reset() {
        inFlight = nil
        pending = nil
    }
}

public struct KeyMapStore {
    public static let defaultsKey = "keyMap.v1"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Unknown or corrupt data gives `KeyMap.defaults`.
    public func load() -> KeyMap {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let map = try? JSONDecoder().decode(KeyMap.self, from: data)
        else { return .defaults }
        return map.sanitized()
    }

    public func save(_ map: KeyMap) {
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// Repeat-while-held timing, driven with explicit millisecond timestamps.
/// Fires on key down, then after `initialDelay` every `interval` until key up, for at most
/// `maxDuration` after key down (a key-up lost over BLE must not repeat forever).
public struct HoldRepeater: Sendable {
    public let initialDelay: Int
    public let interval: Int
    public let maxDuration: Int
    /// Time of the next due fire while held; nil when idle.
    public private(set) var nextFire: Int?
    private var deadline = 0

    public init(initialDelay: Int = 1000, interval: Int = 150, maxDuration: Int = 5000) {
        self.initialDelay = initialDelay
        self.interval = interval
        self.maxDuration = maxDuration
    }

    public var isHeld: Bool { nextFire != nil }

    /// Key went down at `now`. Returns true: fire once immediately.
    public mutating func keyDown(at now: Int) -> Bool {
        nextFire = now + initialDelay
        deadline = now + maxDuration
        return true
    }

    /// Number of repeat fires due at `now` (call from a timer). Stops (isHeld false) after `maxDuration`.
    public mutating func tick(at now: Int) -> Int {
        guard var next = nextFire else { return 0 }
        var count = 0
        while next <= now, next <= deadline {
            count += 1
            next += interval
        }
        nextFire = next > deadline ? nil : next
        return count
    }

    public mutating func keyUp() { nextFire = nil }
}

extension KeyAction {
    public var displayName: String {
        switch self {
        case .backlightDown: "Giảm đèn nền phím"
        case .backlightUp: "Tăng đèn nền phím"
        case .dictation: "Đọc chính tả (Dictation)"
        case .missionControl: "Mission Control"
        case .screenshotRegion: "Chụp vùng màn hình"
        case .launchpad: "Launchpad"
        case .playPause: "Phát/Tạm dừng"
        case .mute: "Tắt tiếng"
        case .volumeDown: "Giảm âm lượng"
        case .volumeUp: "Tăng âm lượng"
        case .sleep: "Ngủ máy (Sleep)"
        case .lockScreen: "Khóa màn hình"
        case .firmwareDefault: "Mặc định của bàn phím"
        case .functionKey(let n): "Phím F\(n)"
        case .openApp(let path):
            "Mở app: " + URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        case .shortcut(let keyCode, let modifiers):
            "Phím tắt: " + Self.shortcutSymbols(keyCode: keyCode, modifiers: modifiers)
        case .nothing: "Không làm gì"
        }
    }

    /// Parameterless actions offered in a picker.
    public static let builtInChoices: [KeyAction] = [
        .firmwareDefault, .backlightDown, .backlightUp, .dictation, .missionControl,
        .screenshotRegion, .launchpad, .playPause, .mute, .volumeDown, .volumeUp,
        .sleep, .nothing,
    ]

    /// The only actions the moon key offers.
    public static let moonKeyChoices: [KeyAction] = [.sleep, .lockScreen, .nothing]

    // CGEventFlags raw values: shift 0x20000, control 0x40000, option 0x80000, command 0x100000.
    private static func shortcutSymbols(keyCode: UInt16, modifiers: UInt64) -> String {
        var s = ""
        if modifiers & 0x40000 != 0 { s += "⌃" }
        if modifiers & 0x80000 != 0 { s += "⌥" }
        if modifiers & 0x20000 != 0 { s += "⇧" }
        if modifiers & 0x100000 != 0 { s += "⌘" }
        return s + (keyCodeNames[keyCode] ?? "#\(keyCode)")
    }

    private static let keyCodeNames: [UInt16: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J",
        40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S",
        17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        49: "Space", 36: "Return", 48: "Tab", 53: "Esc", 51: "Delete",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
}
