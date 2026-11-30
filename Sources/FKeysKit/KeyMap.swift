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

    /// Whether the keyboard must be told to divert this key to FKeys.
    public func shouldDivert(cid: UInt16) -> Bool {
        switch action(for: cid) {
        case .firmwareDefault: false
        case .dictation: cid != f6DictationCID
        default: true
        }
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
        return map
    }

    public func save(_ map: KeyMap) {
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// Repeat-while-held timing, driven with explicit millisecond timestamps.
/// Fires on key down, then after `initialDelay` every `interval` until key up.
public struct HoldRepeater: Sendable {
    public let initialDelay: Int
    public let interval: Int
    /// Time of the next due fire while held; nil when idle.
    public private(set) var nextFire: Int?

    public init(initialDelay: Int = 1000, interval: Int = 150) {
        self.initialDelay = initialDelay
        self.interval = interval
    }

    public var isHeld: Bool { nextFire != nil }

    /// Key went down at `now`. Returns true: fire once immediately.
    public mutating func keyDown(at now: Int) -> Bool {
        nextFire = now + initialDelay
        return true
    }

    /// Number of repeat fires due at `now` (call from a timer).
    public mutating func tick(at now: Int) -> Int {
        guard var next = nextFire else { return 0 }
        var count = 0
        while next <= now {
            count += 1
            next += interval
        }
        nextFire = next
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
