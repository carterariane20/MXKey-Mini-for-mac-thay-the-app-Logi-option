// Connects the HID++ device layer to AppState, the action performer and the HUDs.
import AppKit
import FKeysHID
import FKeysKit
import UserNotifications
import os

@MainActor
final class DeviceController {
    private let state: AppState
    private let levelHUD: LevelHUD
    private let device = HIDPPDevice(softwareID: HIDPP.appSoftwareID)
    private let reprog: ReprogControls
    private let backlight: Backlight
    private let fnLock: FnLock
    private let battery: BatteryMonitor
    private let performer: ActionPerformer
    private var policy: LowBatteryPolicy
    /// Level to restore when battery saving switched the backlight off.
    private var turnedOffForBattery = false
    /// Last non-zero level, used when the backlight is switched back on.
    private var lastLitLevel = 1
    private let log = Logger(subsystem: "com.huytam.fkeys", category: "device")

    init(state: AppState, levelHUD: LevelHUD) {
        self.state = state
        self.levelHUD = levelHUD
        reprog = ReprogControls(device: device)
        backlight = Backlight(device: device)
        fnLock = FnLock(device: device)
        battery = BatteryMonitor(device: device)
        performer = ActionPerformer(keyMap: state.keyMap)
        policy = LowBatteryPolicy(threshold: state.lowBatteryThreshold)
    }

    func start() {
        reprog.onKey = { [weak self] cid, isDown in
            guard let self else { return }
            if isDown { performer.keyDown(cid: cid) } else { performer.keyUp(cid: cid) }
        }
        performer.backlightStep = { [weak self] delta in self?.stepBacklight(delta) }
        backlight.onLevelChanged = { [weak self] level, count in
            guard let self else { return }
            state.backlightLevelCount = count
            showBacklight(enabled: level > 0 || state.backlightEnabled, level: level)
        }
        battery.onBatteryChanged = { [weak self] status in self?.batteryChanged(status) }
        device.addConnectionHandler { [weak self] connected in self?.connectionChanged(connected) }
        wireSettings()

        if !ActionPerformer.hasAccessibility { ActionPerformer.requestAccessibility() }
        // Async form: a completion closure written here would be MainActor-isolated but run
        // on a background queue, which traps in Swift 6.
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        state.refreshPermissions()

        battery.start()
        device.start()
    }

    /// Gives every key back to the keyboard firmware so the top row keeps working after
    /// FKeys quits (diverts otherwise last until the keyboard reconnects).
    func shutdown() async {
        performer.releaseAll()
        guard device.isConnected else { return }
        for cid in reprog.divertedCIDs.sorted() {
            do { try await reprog.setDivert(cid: cid, on: false) } catch {
                log.error("un-divert \(cid) failed: \(String(describing: error), privacy: .public)")
            }
        }
        log.info("keys returned to the keyboard")
    }

    // MARK: Connection

    private func connectionChanged(_ connected: Bool) {
        state.isConnected = connected
        guard connected else {
            performer.releaseAll()
            log.info("keyboard disconnected")
            return
        }
        log.info("keyboard connected")
        Task { @MainActor in
            await syncDiverts()
            await readDeviceState()
            state.refreshPermissions()
        }
    }

    /// Sets every key's divert state from the key map. Done on every connect because the
    /// keyboard may still hold diverts from another app (e.g. Logi Options+).
    private func syncDiverts() async {
        for key in MXKeysMini.keys {
            let divert = state.keyMap.shouldDivert(cid: key.cid)
            do { try await reprog.setDivert(cid: key.cid, on: divert) } catch {
                log.error("divert \(key.cid) -> \(divert) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func readDeviceState() async {
        do {
            let config = try await backlight.config()
            state.backlightEnabled = config.isEnabled
            state.backlightLevel = Int(config.level)
            state.backlightLitSeconds = config.litDurationSeconds
            if config.level > 0 { lastLitLevel = Int(config.level) }
            if config.powerSave != state.backlightPowerSave {
                try await backlight.setPowerSave(state.backlightPowerSave)
            }
            state.backlightLevelCount = backlight.levelCount
        } catch {
            log.error("read backlight failed: \(String(describing: error), privacy: .public)")
        }
        do {
            // Fn Lock on = top row sends F1...F12 = not inverted.
            state.fnLock = !(try await fnLock.read().isInverted)
        } catch {
            log.error("read fn lock failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Settings → device

    private func wireSettings() {
        state.onSetKeyMap = { [weak self] map in
            guard let self else { return }
            performer.keyMap = map
            Task { @MainActor in await self.syncDiverts() }
        }
        state.onSetFnLock = { [weak self] on in
            self?.run("set fn lock") { try await $0.fnLock.setInverted(!on) }
        }
        state.onSetBacklightEnabled = { [weak self] on in
            guard let self else { return }
            let restore = lastLitLevel
            run("set backlight enabled") { controller in
                try await controller.backlight.setEnabled(on, level: on ? restore : nil)
                controller.showBacklight(enabled: on, level: on ? restore : 0)
            }
        }
        state.onSetBacklightLevel = { [weak self] level in
            self?.run("set backlight level") { controller in
                try await controller.setBacklight(level: level)
            }
        }
        state.onSetBacklightPowerSave = { [weak self] on in
            self?.run("set power save") { try await $0.backlight.setPowerSave(on) }
        }
        state.onSetBacklightLitSeconds = { [weak self] seconds in
            self?.run("set lit duration") { try await $0.backlight.setLitDuration(seconds: seconds) }
        }
    }

    private func run(_ what: String, _ body: @escaping @MainActor (DeviceController) async throws -> Void) {
        Task { @MainActor in
            do { try await body(self) } catch {
                log.error("\(what, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: Backlight

    /// Sets a level, switching the backlight on first when needed.
    private func setBacklight(level: Int) async throws {
        if level > 0, !state.backlightEnabled {
            try await backlight.setEnabled(true, level: level)
        } else {
            try await backlight.setLevel(level)
        }
        showBacklight(enabled: state.backlightEnabled || level > 0, level: level)
    }

    /// F4 / F5.
    private func stepBacklight(_ delta: Int) {
        run("step backlight") { controller in
            if !controller.state.backlightEnabled || controller.state.backlightLevel == 0 {
                guard delta > 0 else {
                    controller.showBacklight(enabled: controller.state.backlightEnabled, level: 0)
                    return
                }
                try await controller.setBacklight(level: 1)
                return
            }
            let level = try await controller.backlight.step(delta)
            controller.showBacklight(enabled: true, level: level)
        }
    }

    /// Updates state and shows the level HUD (the keyboard sends no event for host writes).
    private func showBacklight(enabled: Bool, level: Int) {
        state.backlightEnabled = enabled
        state.backlightLevel = level
        if level > 0 { lastLitLevel = level }
        levelHUD.show(level: enabled ? level : -1, count: state.backlightLevelCount)
    }

    // MARK: Battery

    private func batteryChanged(_ status: BatteryStatus) {
        state.batteryPercent = status.percent
        state.isCharging = status.isCharging
        policy.threshold = state.lowBatteryThreshold
        let level = state.backlightEnabled ? state.backlightLevel : 0
        for effect in policy.update(status, backlightLevel: level) {
            switch effect {
            case .notifyLow(let percent):
                notifyLowBattery(percent)
            case .backlightOff:
                guard state.backlightPowerSave else { continue }
                turnedOffForBattery = true
                run("battery saving: backlight off") { controller in
                    try await controller.backlight.setEnabled(false)
                    controller.state.backlightEnabled = false
                    controller.state.backlightLevel = 0
                }
            case .restoreBacklight(let saved):
                guard turnedOffForBattery else { continue }
                turnedOffForBattery = false
                run("battery saving: restore backlight") { controller in
                    try await controller.backlight.setEnabled(true, level: saved)
                    controller.state.backlightEnabled = true
                    controller.state.backlightLevel = saved
                }
            }
        }
    }

    private func notifyLowBattery(_ percent: Int) {
        log.info("low battery \(percent)%")
        let content = UNMutableNotificationContent()
        content.title = "Pin bàn phím yếu"
        content.body = "\(state.deviceName) còn \(percent)%. Hãy sạc bàn phím."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "low-battery", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
