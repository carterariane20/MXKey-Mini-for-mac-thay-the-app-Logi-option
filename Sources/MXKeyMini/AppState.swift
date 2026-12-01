import ApplicationServices
import MXKeyKit
import Foundation
import Observation
import OSLog
import ServiceManagement

private let log = Logger(subsystem: "com.huytam.mxkeymini", category: "state")

/// Everything the UI shows. The device layer writes the plain properties;
/// the UI calls the `set…` methods, which update optimistically and notify the intent closures.
@MainActor @Observable
final class AppState {
    // MARK: Connection
    var isConnected = false
    var deviceName = "MX Keys Mini"
    /// Why the keyboard cannot be used although it may be there (open failed, no replies).
    var deviceProblem: String?
    /// Logi Options+ also handles the keys, so actions may run twice.
    var logiOptionsRunning = false

    // MARK: Battery
    var batteryPercent: Int?
    var isCharging = false
    var lowBatteryThreshold: Int {
        didSet {
            defaults.set(lowBatteryThreshold, forKey: Keys.lowBattery)
            onSetLowBatteryThreshold?(lowBatteryThreshold)
        }
    }
    /// The low-battery banner cannot appear (notifications denied in System Settings).
    var notificationsDenied = false
    var showBatteryPercentInMenuBar: Bool {
        didSet { defaults.set(showBatteryPercentInMenuBar, forKey: Keys.showPercent) }
    }

    // MARK: Keys
    var keyMap: KeyMap {
        didSet { KeyMapStore(defaults: defaults).save(keyMap) }
    }
    /// nil = unknown (not read from the keyboard yet).
    var fnLock: Bool?
    /// Keys whose divert write failed after a retry (their action does not run).
    var divertFailures: Set<UInt16> = []

    // MARK: Backlight
    var backlightEnabled = false
    var backlightLevel = 0
    var backlightLevelCount = 8
    /// Turn the backlight off below `lowBatteryThreshold`.
    var backlightPowerSave: Bool {
        didSet { defaults.set(backlightPowerSave, forKey: Keys.powerSave) }
    }
    /// How long the keys stay lit after hands move away.
    var backlightLitSeconds = 30

    /// Allowed values for `backlightLitSeconds`, in seconds.
    static let litSecondsSteps = [5, 10, 15, 30, 60, 120, 300, 600, 1800]

    // MARK: App
    var capsLockHUDEnabled: Bool {
        didSet { defaults.set(capsLockHUDEnabled, forKey: Keys.capsHUD) }
    }
    var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: Keys.showIcon) }
    }
    var showSettingsOnLaunch: Bool {
        didSet { defaults.set(showSettingsOnLaunch, forKey: Keys.showSettings) }
    }
    private(set) var launchAtLogin = false
    /// Set when login-item registration failed or needs approval in System Settings.
    private(set) var launchAtLoginMessage: String?
    private(set) var launchAtLoginNeedsApproval = false
    var hasAccessibility = false
    var hasInputMonitoring = false

    // MARK: Intents (wired by the main session)
    var onSetKeyMap: ((KeyMap) -> Void)?
    var onSetFnLock: ((Bool) -> Void)?
    var onSetBacklightEnabled: ((Bool) -> Void)?
    var onSetBacklightLevel: ((Int) -> Void)?
    var onSetBacklightPowerSave: ((Bool) -> Void)?
    var onSetBacklightLitSeconds: ((Int) -> Void)?
    var onSetLowBatteryThreshold: ((Int) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let lowBattery = "lowBatteryThreshold"
        static let showPercent = "showBatteryPercentInMenuBar"
        static let powerSave = "backlightPowerSave"
        static let capsHUD = "capsLockHUDEnabled"
        static let showIcon = "showMenuBarIcon"
        static let showSettings = "showSettingsOnLaunch"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lowBatteryThreshold = defaults.object(forKey: Keys.lowBattery) as? Int ?? 20
        showBatteryPercentInMenuBar = defaults.object(forKey: Keys.showPercent) as? Bool ?? true
        backlightPowerSave = defaults.object(forKey: Keys.powerSave) as? Bool ?? true
        capsLockHUDEnabled = defaults.object(forKey: Keys.capsHUD) as? Bool ?? true
        showMenuBarIcon = defaults.object(forKey: Keys.showIcon) as? Bool ?? true
        showSettingsOnLaunch = defaults.object(forKey: Keys.showSettings) as? Bool ?? false
        keyMap = KeyMapStore(defaults: defaults).load()
        refreshLaunchAtLogin()
        refreshPermissions()
    }

    /// Fake connected keyboard for screenshots (`MXKEY_SAMPLE=1`).
    func applySampleData() {
        isConnected = true
        batteryPercent = 35
        isCharging = false
        backlightEnabled = true
        backlightLevel = 3
        fnLock = false
        hasAccessibility = true
        hasInputMonitoring = true
    }

    // MARK: Intents from the UI

    func setAction(_ action: KeyAction, for cid: UInt16) {
        keyMap.set(action, for: cid)
        onSetKeyMap?(keyMap)
    }

    func resetKeyMap() {
        keyMap.resetToDefaults()
        onSetKeyMap?(keyMap)
    }

    func setFnLock(_ on: Bool) {
        fnLock = on
        onSetFnLock?(on)
    }

    func setBacklightEnabled(_ on: Bool) {
        backlightEnabled = on
        onSetBacklightEnabled?(on)
    }

    func setBacklightLevel(_ level: Int) {
        let clamped = min(max(level, 0), max(backlightLevelCount, 1) - 1)
        backlightLevel = clamped
        onSetBacklightLevel?(clamped)
    }

    func setBacklightPowerSave(_ on: Bool) {
        backlightPowerSave = on
        onSetBacklightPowerSave?(on)
    }

    func setBacklightLitSeconds(_ seconds: Int) {
        guard seconds != backlightLitSeconds else { return }
        backlightLitSeconds = seconds
        onSetBacklightLitSeconds?(seconds)
    }

    // MARK: System state

    /// The app always starts at login. When the user turned it off in System Settings only they can allow it again.
    func ensureLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        if status != .enabled && status != .requiresApproval {
            launchAtLoginMessage = nil
            do {
                try SMAppService.mainApp.register()
            } catch {
                log.error("launch at login failed: \(error.localizedDescription, privacy: .public)")
                launchAtLoginMessage = "Không thể đổi mục mở khi đăng nhập: \(error.localizedDescription)"
            }
        }
        refreshLaunchAtLogin()
    }

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        launchAtLoginNeedsApproval = status == .requiresApproval
        if launchAtLoginNeedsApproval {
            launchAtLoginMessage = "Cần bật MXKey Mini trong Cài đặt hệ thống > Chung > Mục đăng nhập."
        } else if launchAtLoginMessage?.hasPrefix("Cần bật") == true {
            launchAtLoginMessage = nil
        }
    }

    func refreshPermissions() {
        hasAccessibility = AXIsProcessTrusted()
        hasInputMonitoring = CGPreflightListenEventAccess()
    }
}
