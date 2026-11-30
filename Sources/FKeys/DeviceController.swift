// Connects the HID++ device layer to AppState, the action performer and the HUDs.
import AppKit
import Darwin
import FKeysHID
import FKeysKit
import IOKit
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
    private let defaults = UserDefaults.standard
    /// Last non-zero level, used when the backlight is switched back on.
    private var lastLitLevel = 1
    /// Divert state known to be set on the keyboard (missing = unknown). This controller is
    /// the only divert writer; `syncTask` brings the keyboard from this to the key map's set.
    private var applied: [UInt16: Bool] = [:]
    private var syncTask: Task<Void, Never>?
    private var isQuitting = false
    /// Backlight config read since the last connect; the battery policy waits for it.
    private var backlightKnown = false
    private var backlightReread: Task<Void, Never>?
    private var backlightRereadAgain = false
    private var observers: [NSObjectProtocol] = []
    private var housekeeping: Timer?
    private let log = Logger(subsystem: "com.huytam.fkeys", category: "device")

    private enum Keys {
        static let notified = "lowBatteryNotified"
        static let savedLevel = "batterySavingSavedLevel"
    }

    init(state: AppState, levelHUD: LevelHUD) {
        self.state = state
        self.levelHUD = levelHUD
        reprog = ReprogControls(device: device)
        backlight = Backlight(device: device)
        fnLock = FnLock(device: device)
        battery = BatteryMonitor(device: device)
        battery.refreshesOnConnect = false
        performer = ActionPerformer(keyMap: state.keyMap)
        policy = LowBatteryPolicy(threshold: state.lowBatteryThreshold,
                                  hasNotified: defaults.bool(forKey: Keys.notified),
                                  savedBacklightLevel: defaults.object(forKey: Keys.savedLevel) as? Int)
    }

    func start() {
        reprog.onKey = { [weak self] cid, isDown in
            guard let self else { return }
            if isDown { performer.keyDown(cid: cid) } else { performer.keyUp(cid: cid) }
        }
        performer.backlightStep = { [weak self] delta in self?.stepBacklight(delta) ?? false }
        backlight.onLevelChanged = { [weak self] _, _ in self?.backlightEventReceived() }
        fnLock.onEvent = { [weak self] in self?.refreshFnLock() }
        battery.onBatteryChanged = { [weak self] status in self?.batteryChanged(status) }
        device.addNotificationHandler { [weak self] message in self?.wirelessStatusEvent(message) }
        device.addConnectionHandler { [weak self] connected in self?.connectionChanged(connected) }
        device.onOpenErrorChanged = { [weak self] _ in self?.updateDeviceProblem() }
        device.onResponsivenessChanged = { [weak self] _ in self?.updateDeviceProblem() }
        wireSettings()
        observeSystem()

        ActionPerformer.requestAccessibilityOnce()
        // Async form: a completion closure written here would be MainActor-isolated but run
        // on a background queue, which traps in Swift 6.
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await refreshNotificationSettings()
        }
        state.refreshPermissions()
        checkLogiOptions()

        battery.start()
        device.start()
    }

    /// Gives every key back to the keyboard firmware so the top row keeps working after
    /// FKeys quits (diverts otherwise last until the keyboard reconnects).
    func shutdown() async {
        isQuitting = true
        performer.releaseAll()
        syncTask?.cancel()
        await syncTask?.value
        guard device.isConnected else { return }
        // Every key not known to be un-diverted (diverted or unknown).
        for key in MXKeysMini.keys where applied[key.cid] != false {
            do {
                try await reprog.setDivert(cid: key.cid, on: false)
                applied[key.cid] = false
            } catch {
                log.error("un-divert \(key.cid) failed: \(String(describing: error), privacy: .public)")
            }
        }
        log.info("keys returned to the keyboard")
    }

    // MARK: Connection

    private func connectionChanged(_ connected: Bool) {
        state.isConnected = connected
        updateDeviceProblem()
        guard connected else {
            performer.releaseAll()
            syncTask?.cancel()
            applied = [:]
            backlightKnown = false
            log.info("keyboard disconnected")
            return
        }
        log.info("keyboard connected")
        // Diverts first, so the first key press after a reconnect already reaches FKeys.
        scheduleSync(full: true)
        Task { @MainActor in
            await syncTask?.value
            await readDeviceState()
            await battery.refresh()
            _ = try? await device.featureIndex(of: HIDPPFeature.wirelessDeviceStatus)
            state.refreshPermissions()
        }
    }

    /// Keys the key map needs diverted; maintained while disconnected (it is the key map).
    private var desiredDiverts: Set<UInt16> { state.keyMap.divertedCIDs() }

    /// Runs after any sync still in progress. `full`: the keyboard's state is unknown (connect,
    /// wake), so every key is written; otherwise only keys whose desired state changed.
    private func scheduleSync(full: Bool) {
        if full { applied = [:] }
        let previous = syncTask
        previous?.cancel()
        syncTask = Task { @MainActor in
            await previous?.value
            await self.runSync()
        }
    }

    private func runSync() async {
        var failed: Set<UInt16> = []
        for attempt in 0..<2 {
            guard !Task.isCancelled, !isQuitting, device.isConnected else { return }
            let changes = divertChanges(applied: applied, desired: desiredDiverts)
            if changes.isEmpty { break }
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(300)) }
            failed = []
            for change in changes {
                guard !Task.isCancelled, !isQuitting else { return }
                do {
                    try await reprog.setDivert(cid: change.cid, on: change.divert)
                    applied[change.cid] = change.divert
                } catch {
                    failed.insert(change.cid)
                    log.error("divert \(change.cid) -> \(change.divert) failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
        state.divertFailures = failed
    }

    /// After a Mac wake the keyboard may have dropped its (temporary) diverts without a reconnect.
    private func verifyDiverts() {
        guard device.isConnected, let probe = desiredDiverts.sorted().first else { return }
        Task { @MainActor in
            do {
                if try await reprog.reporting(cid: probe).isDiverted { return }
                log.info("diverts lost (cid \(probe)); re-applying")
            } catch {
                log.error("divert check failed: \(String(describing: error), privacy: .public)")
            }
            scheduleSync(full: true)
        }
    }

    /// WIRELESS_DEVICE_STATUS (0x1D4B) event: the keyboard reconnected its link (e.g. woke up)
    /// and has reset its diverts, possibly without an IOKit removal.
    private func wirelessStatusEvent(_ message: HIDPPMessage) {
        guard let index = device.cachedFeatureIndex(of: HIDPPFeature.wirelessDeviceStatus),
              message.featureIndex == index, message.softwareID == 0 else { return }
        log.info("wireless status event \(message.description, privacy: .public)")
        performer.releaseAll()
        reprog.releaseAll()
        scheduleSync(full: true)
        Task { @MainActor in
            await syncTask?.value
            await readDeviceState()
        }
    }

    private func readDeviceState() async {
        do {
            try await backlight.info()
            state.backlightLevelCount = backlight.levelCount
            let config = try await backlight.config()
            applyBacklight(config)
            if config.powerSave != state.backlightPowerSave {
                try await backlight.setPowerSave(state.backlightPowerSave)
            }
            backlightKnown = true
        } catch {
            log.error("read backlight failed: \(String(describing: error), privacy: .public)")
        }
        await readFnLock()
        evaluateBatteryPolicy()
    }

    private func applyBacklight(_ config: BacklightConfig) {
        state.backlightEnabled = config.isEnabled
        state.backlightLevel = Int(config.level)
        state.backlightLitSeconds = config.litDurationSeconds
        if config.level > 0 { lastLitLevel = Int(config.level) }
    }

    private func readFnLock() async {
        do {
            // Fn Lock on = top row sends F1...F12 = not inverted.
            state.fnLock = !(try await fnLock.read().isInverted)
        } catch {
            log.error("read fn lock failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Fn+Esc on the keyboard changes it without telling us reliably: re-read on events and
    /// whenever the menu or Settings opens.
    private func refreshFnLock() {
        guard device.isConnected else { return }
        Task { @MainActor in await readFnLock() }
    }

    // MARK: System events

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        })
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkLogiOptions() }
            })
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.userLooked() }
        })
        // The menu bar menu opening (the app is not activated for it).
        observers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.userLooked() }
        })
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.device.lastOpenError != nil { self.device.retryOpen() }
                self.checkLogiOptions()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        housekeeping = timer
    }

    private func didWake() {
        log.info("Mac woke")
        performer.releaseAll()
        reprog.releaseAll()
        device.resetResponsiveness()
        device.retryOpen()
        verifyDiverts()
    }

    /// Menu or Settings opened: cheap re-checks of what may have changed behind our back.
    private func userLooked() {
        state.refreshPermissions()
        device.resetResponsiveness()
        device.retryOpen()
        refreshFnLock()
        checkLogiOptions()
        Task { await refreshNotificationSettings() }
    }

    private func updateDeviceProblem() {
        if let code = device.lastOpenError, !device.isConnected {
            state.deviceProblem = switch code {
            case kIOReturnNotPermitted: "Cần quyền Input Monitoring (Giám sát đầu vào)"
            case kIOReturnExclusiveAccess: "Bàn phím đang bị app khác giữ độc quyền (vd. Karabiner)"
            default: "Không mở được bàn phím (\(ioReturnString(code)))"
            }
        } else if device.isConnected, !device.isResponsive {
            state.deviceProblem = "Bàn phím không phản hồi"
        } else {
            state.deviceProblem = nil
        }
    }

    private func checkLogiOptions() {
        let running = Self.isProcessRunning("logioptionsplus_agent")
        if running != state.logiOptionsRunning {
            if running { log.info("Logi Options+ agent is running") }
            state.logiOptionsRunning = running
        }
    }

    private static func isProcessRunning(_ name: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: 4096)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var buffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(max(count, 0)) where pid > 0 {
            if proc_name(pid, &buffer, UInt32(buffer.count)) > 0, String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) == name { return true }
        }
        return false
    }

    private func refreshNotificationSettings() async {
        state.notificationsDenied = await Self.notificationAuthorization() == .denied
    }

    nonisolated private static func notificationAuthorization() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: Settings → device

    private func wireSettings() {
        state.onSetKeyMap = { [weak self] map in
            guard let self else { return }
            performer.keyMap = map
            // A held key must not keep repeating its old action.
            performer.releaseAll()
            if device.isConnected { scheduleSync(full: false) }
        }
        state.onSetFnLock = { [weak self] on in
            self?.run("set fn lock") { try await $0.fnLock.setInverted(!on) }
        }
        state.onSetBacklightEnabled = { [weak self] on in
            guard let self else { return }
            userChangedBacklight()
            let restore = lastLitLevel
            run("set backlight enabled") { controller in
                try await controller.backlight.setEnabled(on, level: on ? restore : nil)
                controller.showBacklight(enabled: on, level: on ? restore : 0)
            }
        }
        state.onSetBacklightLevel = { [weak self] level in
            guard let self else { return }
            userChangedBacklight()
            showBacklight(enabled: true, level: level)
            run("set backlight level") { controller in try await controller.setBacklight(level: level) }
        }
        state.onSetBacklightPowerSave = { [weak self] on in
            guard let self else { return }
            if !on, let level = policy.cancelSaving() {
                savePolicyState()
                restoreBacklight(level)
            }
            run("set power save") { try await $0.backlight.setPowerSave(on) }
            if on { evaluateBatteryPolicy() }
        }
        state.onSetBacklightLitSeconds = { [weak self] seconds in
            self?.run("set lit duration") { try await $0.backlight.setLitDuration(seconds: seconds) }
        }
        state.onSetLowBatteryThreshold = { [weak self] _ in self?.evaluateBatteryPolicy() }
    }

    /// Runs a device write; on failure the optimistic UI state is replaced by the device's.
    private func run(_ what: String, _ body: @escaping @MainActor (DeviceController) async throws -> Void) {
        Task { @MainActor in
            do { try await body(self) } catch {
                log.error("\(what, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                guard device.isConnected else { return }
                await readDeviceState()
            }
        }
    }

    // MARK: Backlight

    /// The user set the backlight: battery saving no longer owns it.
    private func userChangedBacklight() {
        guard policy.savedBacklightLevel != nil else { return }
        policy.forgetSavedBacklight()
        savePolicyState()
    }

    /// Sets a level, switching the backlight on first when needed.
    private func setBacklight(level: Int) async throws {
        if level > 0, !(try await backlight.config()).isEnabled {
            try await backlight.setEnabled(true, level: level)
        } else {
            try await backlight.setLevel(level)
        }
    }

    /// A key mapped to backlight up/down (not F4/F5: those pass through to the keyboard).
    /// Returns false at the limit so a held key stops repeating.
    private func stepBacklight(_ delta: Int) -> Bool {
        guard device.isConnected else { return false }
        userChangedBacklight()
        let top = state.backlightLevelCount - 1
        guard state.backlightEnabled else {
            guard delta > 0 else {
                levelHUD.show(level: -1, count: state.backlightLevelCount)
                return false
            }
            showBacklight(enabled: true, level: lastLitLevel)
            let level = lastLitLevel
            run("step backlight on") { try await $0.backlight.setEnabled(true, level: level) }
            return true
        }
        let current = backlight.targetLevel ?? state.backlightLevel
        let target = min(max(current + delta, 0), top)
        showBacklight(enabled: true, level: target)
        guard target != current else { return false }
        // Coalesced in Backlight: while one write is in flight only the newest level waits.
        run("step backlight") { try await $0.backlight.setLevel(target) }
        return target > 0 && target < top
    }

    /// 0x1982 event (e.g. native F4/F5). Host writes send none. Re-reads the config (coalesced)
    /// and shows the HUD only when the level or on/off actually changed.
    private func backlightEventReceived() {
        guard backlightReread == nil else {
            backlightRereadAgain = true
            return
        }
        backlightReread = Task { @MainActor in
            defer { backlightReread = nil }
            repeat {
                backlightRereadAgain = false
                guard let config = try? await backlight.config() else { return }
                let changed = config.isEnabled != state.backlightEnabled || Int(config.level) != state.backlightLevel
                applyBacklight(config)
                if changed {
                    userChangedBacklight()
                    levelHUD.show(level: config.isEnabled ? Int(config.level) : -1, count: state.backlightLevelCount)
                }
            } while backlightRereadAgain
        }
    }

    /// Updates state and shows the level HUD (user-initiated changes only).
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
        evaluateBatteryPolicy()
    }

    /// Runs once the backlight state is known (after readDeviceState), on every battery
    /// change and when the threshold or power-save setting changes.
    private func evaluateBatteryPolicy() {
        guard backlightKnown, let status = battery.status else { return }
        policy.threshold = state.lowBatteryThreshold
        let lit = state.backlightPowerSave && state.backlightEnabled ? state.backlightLevel : 0
        for effect in policy.update(status, backlightLevel: lit) {
            switch effect {
            case .notifyLow(let percent):
                notifyLowBattery(percent)
            case .backlightOff:
                run("battery saving: backlight off") { controller in
                    try await controller.backlight.setEnabled(false)
                    controller.state.backlightEnabled = false
                    controller.state.backlightLevel = 0
                }
            case .restoreBacklight(let level):
                restoreBacklight(level)
            }
        }
        savePolicyState()
    }

    private func restoreBacklight(_ level: Int) {
        run("battery saving: restore backlight") { controller in
            try await controller.backlight.setEnabled(true, level: level)
            controller.state.backlightEnabled = true
            controller.state.backlightLevel = level
        }
    }

    /// Kept across launches: a relaunch neither repeats the notification nor loses the level
    /// battery saving switched off.
    private func savePolicyState() {
        defaults.set(policy.hasNotified, forKey: Keys.notified)
        if let level = policy.savedBacklightLevel {
            defaults.set(level, forKey: Keys.savedLevel)
        } else {
            defaults.removeObject(forKey: Keys.savedLevel)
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
