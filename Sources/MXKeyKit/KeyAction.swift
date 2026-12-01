// Contract shared by every module. Owned by the main session; change only with its approval.

/// What a key does when pressed.
public enum KeyAction: Codable, Hashable, Sendable {
    case backlightDown
    case backlightUp
    case dictation
    case missionControl
    case screenshotRegion
    case launchpad
    case playPause
    case mute
    case volumeDown
    case volumeUp
    case sleep
    /// Lock the screen (macOS's own ⌃⌘Q shortcut). Never firmware-native, so the key is diverted.
    case lockScreen
    /// Do not divert: the keyboard firmware sends its own default for this key.
    case firmwareDefault
    /// Send the plain F-key (F1…F12) keystroke.
    case functionKey(number: Int)
    case openApp(path: String)
    /// A keyboard shortcut: macOS virtual key code + CGEventFlags raw value.
    case shortcut(keyCode: UInt16, modifiers: UInt64)
    case nothing

    /// Actions that keep firing while the key is held (volume, backlight).
    public var repeatsWhileHeld: Bool {
        switch self {
        case .volumeDown, .volumeUp, .backlightDown, .backlightUp: true
        default: false
        }
    }
}

/// One physical key on the MX Keys Mini top row that MXKey Mini can reassign.
public struct PhysicalKey: Hashable, Sendable, Identifiable {
    /// Logitech control ID (CID) reported by HID++ feature 0x1B04.
    public let cid: UInt16
    /// Label printed on the key, e.g. "F4" or "" for the unnamed volume-up key.
    public let label: String
    /// SF Symbol that looks like the icon printed on the key.
    public let symbol: String
    public let defaultAction: KeyAction
    public var id: UInt16 { cid }

    public init(cid: UInt16, label: String, symbol: String, defaultAction: KeyAction) {
        self.cid = cid
        self.label = label
        self.symbol = symbol
        self.defaultAction = defaultAction
    }
}

public enum MXKeysMini {
    /// CID of the moon key, which offers only `KeyAction.moonKeyChoices`.
    public static let moonCID: UInt16 = 285
    public static let vendorID = 0x046D
    public static let productID = 0xB36A

    /// Left to right. CIDs come from the Logi Options+ settings on this Mac;
    /// the F7 and F9 pairings are confirmed by the HID++ spike (see docs/VERIFY.md).
    public static let keys: [PhysicalKey] = [
        PhysicalKey(cid: 226, label: "F4", symbol: "sun.min", defaultAction: .backlightDown),
        PhysicalKey(cid: 227, label: "F5", symbol: "sun.max", defaultAction: .backlightUp),
        PhysicalKey(cid: 259, label: "F6", symbol: "mic.badge.plus", defaultAction: .dictation),
        PhysicalKey(cid: 264, label: "F7", symbol: "face.smiling", defaultAction: .missionControl),
        PhysicalKey(cid: 266, label: "F8", symbol: "camera.viewfinder", defaultAction: .screenshotRegion),
        PhysicalKey(cid: 284, label: "F9", symbol: "mic.slash", defaultAction: .launchpad),
        PhysicalKey(cid: 229, label: "F10", symbol: "playpause", defaultAction: .playPause),
        PhysicalKey(cid: 231, label: "F11", symbol: "speaker.slash", defaultAction: .mute),
        PhysicalKey(cid: 232, label: "F12", symbol: "speaker.wave.1", defaultAction: .volumeDown),
        PhysicalKey(cid: 233, label: "", symbol: "speaker.wave.3", defaultAction: .volumeUp),
        PhysicalKey(cid: moonCID, label: "", symbol: "moon", defaultAction: .sleep),
    ]
}
