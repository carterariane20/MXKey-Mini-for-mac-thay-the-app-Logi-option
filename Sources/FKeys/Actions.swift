import AppKit
import ApplicationServices
import FKeysKit
import IOKit.pwr_mgt
import os

@MainActor
final class ActionPerformer {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        // Literal value of kAXTrustedCheckOptionPrompt (the C global is not concurrency-safe in Swift 6).
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    var keyMap: KeyMap
    /// +1 / -1. Implemented by the HID module.
    var backlightStep: ((Int) -> Void)?

    private let log = Logger(subsystem: "com.huytam.fkeys", category: "action")
    private var repeaters: [UInt16: HoldRepeater] = [:]
    private var repeatActions: [UInt16: KeyAction] = [:]
    private var timer: Timer?

    init(keyMap: KeyMap = KeyMapStore().load()) { self.keyMap = keyMap }

    private static func nowMs() -> Int { Int(DispatchTime.now().uptimeNanoseconds / 1_000_000) }

    // MARK: Key events

    func keyDown(cid: UInt16) {
        let action = keyMap.action(for: cid)
        perform(action, cid: cid)
        guard action.repeatsWhileHeld else { return }
        var r = HoldRepeater()
        _ = r.keyDown(at: Self.nowMs())
        repeaters[cid] = r
        repeatActions[cid] = action
        startTimerIfNeeded()
    }

    func keyUp(cid: UInt16) {
        repeaters[cid] = nil
        repeatActions[cid] = nil
        if repeaters.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Stops every held-key repeat. Call when the keyboard disconnects, since its key-up never arrives.
    func releaseAll() {
        repeaters.removeAll()
        repeatActions.removeAll()
        timer?.invalidate()
        timer = nil
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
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
            for _ in 0..<n { perform(action, cid: cid) }
        }
    }

    // MARK: Perform

    func perform(_ action: KeyAction) { perform(action, cid: nil) }

    private func perform(_ action: KeyAction, cid: UInt16?) {
        log.info("action cid=\(cid.map(String.init) ?? "-", privacy: .public) \(String(describing: action), privacy: .public)")
        switch action {
        case .backlightDown: backlightStep?(-1)
        case .backlightUp: backlightStep?(1)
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
        case .firmwareDefault, .nothing: break
        case .functionKey(let n): if let code = Self.fKeyCodes[n] { postKey(code, flags: []) }
        case .openApp(let path):
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
        case .shortcut(let keyCode, let modifiers):
            postKey(CGKeyCode(keyCode), flags: CGEventFlags(rawValue: modifiers))
        }
    }

    // MARK: Helpers

    private static let fKeyCodes: [Int: CGKeyCode] = [
        1: 122, 2: 120, 3: 99, 4: 118, 5: 96, 6: 97, 7: 98, 8: 100, 9: 101, 10: 109, 11: 103, 12: 111,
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
            e?.flags = flags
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
