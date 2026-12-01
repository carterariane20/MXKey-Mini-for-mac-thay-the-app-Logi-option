import AppKit
import ApplicationServices
import MXKeyKit
import IOKit.pwr_mgt
import os

@MainActor
final class ActionPerformer {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt only the first time ever (it is noisy on every launch);
    /// after that the menu and Settings point to System Settings instead.
    static func requestAccessibilityOnce(defaults: UserDefaults = .standard) {
        let key = "didPromptAccessibility"
        guard !hasAccessibility, !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        requestAccessibility()
    }

    static func requestAccessibility() {
        // Literal value of kAXTrustedCheckOptionPrompt (the C global is not concurrency-safe in Swift 6).
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    var keyMap: KeyMap
    /// +1 / -1. Returns false when the level is at its limit, which ends a held-key repeat.
    var backlightStep: ((Int) -> Bool)?

    private let log = Logger(subsystem: "com.huytam.mxkeymini", category: "action")
    private var repeaters: [UInt16: HoldRepeater] = [:]
    private var repeatActions: [UInt16: KeyAction] = [:]
    private var timer: Timer?

    init(keyMap: KeyMap = KeyMapStore().load()) { self.keyMap = keyMap }

    private static func nowMs() -> Int { Int(DispatchTime.now().uptimeNanoseconds / 1_000_000) }

    // MARK: Key events

    func keyDown(cid: UInt16) {
        let action = keyMap.action(for: cid)
        let canRepeat = perform(action, cid: cid)
        guard action.repeatsWhileHeld, canRepeat else { return }
        var r = HoldRepeater()
        _ = r.keyDown(at: Self.nowMs())
        repeaters[cid] = r
        repeatActions[cid] = action
        scheduleTimer()
    }

    func keyUp(cid: UInt16) {
        repeaters[cid] = nil
        repeatActions[cid] = nil
        scheduleTimer()
    }

    /// Stops every held-key repeat. Call when the keyboard disconnects, since its key-up never arrives.
    func releaseAll() {
        repeaters.removeAll()
        repeatActions.removeAll()
        timer?.invalidate()
        timer = nil
    }

    /// One-shot timer at the earliest due repeat (none while nothing is held).
    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard let next = repeaters.values.compactMap(\.nextFire).min() else { return }
        let delay = max(Double(next - Self.nowMs()) / 1000, 0.001)
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // .common so repeats keep running while the menu bar menu is open.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = Self.nowMs()
        for cid in Array(repeaters.keys) {
            guard var r = repeaters[cid], let action = repeatActions[cid] else { continue }
            let n = r.tick(at: now)
            repeaters[cid] = r
            for _ in 0..<n where repeaters[cid] != nil {
                if !perform(action, cid: cid) { repeaters[cid] = nil }
            }
            // Capped (no key-up came) or stopped at a limit.
            if repeaters[cid]?.isHeld != true {
                repeaters[cid] = nil
                repeatActions[cid] = nil
            }
        }
        scheduleTimer()
    }

    // MARK: Perform

    func perform(_ action: KeyAction) { perform(action, cid: nil) }

    /// Returns false when repeating this action further is pointless (backlight at its limit).
    @discardableResult
    private func perform(_ action: KeyAction, cid: UInt16?) -> Bool {
        log.info("action cid=\(cid.map(String.init) ?? "-", privacy: .public) \(String(describing: action), privacy: .public)")
        switch action {
        case .backlightDown: return backlightStep?(-1) ?? false
        case .backlightUp: return backlightStep?(1) ?? false
        case .volumeUp: postMediaKey(0)
        case .volumeDown: postMediaKey(1)
        case .mute: postMediaKey(7)
        case .playPause: postMediaKey(16)
        case .missionControl: openSystemApp("Mission Control")
        case .launchpad: openSystemApp("Launchpad")
        case .screenshotRegion: postKey(21, flags: [.maskCommand, .maskShift])
        case .dictation:
            // Dictation has no public API. The dictation key on Apple keyboards is virtual
            // key code 176; macOS starts Dictation when it sees it if the Dictation shortcut
            // is "Press Microphone key". Unverified on this Mac. Fallback: set a custom
            // shortcut in System Settings > Keyboard > Dictation and map the key to .shortcut.
            postKey(176, flags: [])
        case .sleep: sleepSystem()
        // macOS's own Lock Screen shortcut: ⌃⌘Q.
        case .lockScreen: postKey(12, flags: [.maskControl, .maskCommand])
        case .firmwareDefault, .nothing: break
        case .functionKey(let n): if let code = Self.functionKeyCodes[n] { postKey(code, flags: []) }
        case .openApp(let path):
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
        case .shortcut(let keyCode, let modifiers):
            postKey(CGKeyCode(keyCode), flags: CGEventFlags(rawValue: modifiers))
        }
        return true
    }

    // MARK: Helpers

    private static let functionKeyCodes: [Int: CGKeyCode] = [
        1: 122, 2: 120, 3: 99, 4: 118, 5: 96, 6: 97, 7: 98, 8: 100, 9: 101, 10: 109, 11: 103, 12: 111,
    ]

    /// Keys whose real events carry the Fn flag (F1-F20, arrows, Home/End/PgUp/PgDn, forward delete);
    /// macOS symbolic hotkeys (ctrl+left, F11 Show Desktop) are registered with it.
    private static let fnFlagKeyCodes: Set<CGKeyCode> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        105, 107, 113, 106, 64, 79, 80, 90,
        123, 124, 125, 126,
        115, 119, 116, 121,
        117,
    ]

    /// NX system-defined media key: down then up, so macOS shows its own HUD.
    private func postMediaKey(_ keyType: Int) {
        for down in [true, false] {
            let flags = down ? 0xA00 : 0xB00
            let data1 = (keyType << 16) | flags
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                timestamp: 0, windowNumber: 0, context: nil,
                subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private func postKey(_ code: CGKeyCode, flags: CGEventFlags) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = Self.fnFlagKeyCodes.contains(code) ? flags.union(.maskSecondaryFn) : flags
            e?.post(tap: .cghidEventTap)
        }
    }

    private func openSystemApp(_ name: String) {
        let candidates = ["/System/Applications/\(name).app", "/Applications/\(name).app"]
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            log.error("app not found: \(name, privacy: .public)")
            return
        }
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
    }

    private func sleepSystem() {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { return }
        IOPMSleepSystem(port)
        IOServiceClose(port)
    }
}
