import AppKit
import MXKeyKit
import OSLog
import SwiftUI
import UserNotifications

private let log = Logger(subsystem: "com.huytam.mxkeymini", category: "app")

@main
struct MXKeyMiniApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        let state = delegate.state
        // Only write real changes: an @Observable set of the same value still invalidates the view,
        // and SwiftUI writes the binding on every update, which would loop forever.
        MenuBarExtra(isInserted: Binding(
            get: { state.showMenuBarIcon },
            set: { if state.showMenuBarIcon != $0 { state.showMenuBarIcon = $0 } })) {
            MenuBarContent()
                .environment(delegate.state)
        } label: {
            MenuBarLabel()
                .environment(delegate.state)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(delegate.state)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let state = AppState()
    let capsLockHUD = CapsLockHUD()
    let levelHUD = LevelHUD()
    private var deviceController: DeviceController?

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override init() {
        super.init()
        if environment["MXKEY_SAMPLE"] == "1" || environment["MXKEY_SNAPSHOT"] != nil {
            state.applySampleData()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let dir = environment["MXKEY_SNAPSHOT"] {
            renderSnapshots(to: URL(fileURLWithPath: dir, isDirectory: true))
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)
        // Without a delegate the low-battery banner is hidden while the app is active.
        UNUserNotificationCenter.current().delegate = self

        capsLockHUD.isEnabled = state.capsLockHUDEnabled
        capsLockHUD.start()
        trackCapsLockSetting()
        CapsLockHUD.demoIfRequested()

        if environment["MXKEY_OPEN_SETTINGS"] == "1" {
            // MenuBarLabel owns `openSettings` and listens for this.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                NotificationCenter.default.post(name: .mxkeyOpenSettings, object: nil)
            }
        }

        if environment["MXKEY_SAMPLE"] != "1" {
            state.ensureLaunchAtLogin()
        }

        if state.showSettingsOnLaunch {
            // SwiftUI builds the main menu after launch: wait for it, retry a few times.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                for _ in 0..<5 {
                    NSApp.activate()
                    if openSettingsWindow() { return }
                    try? await Task.sleep(for: .milliseconds(300))
                }
                log.error("Settings menu item not found at launch")
            }
        }

        // MARK: Device wiring (main session)
        // Sample mode shows fake data only; never touch the real keyboard there.
        if environment["MXKEY_SAMPLE"] != "1" {
            let controller = DeviceController(state: state, levelHUD: levelHUD)
            controller.start()
            deviceController = controller
        }

        // `kill` / logout / Ctrl+C send SIGTERM / SIGINT / SIGHUP: quit through NSApp so the keys are given back.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                // Not directly: this runs inside a main-queue drain, and `.terminateLater`'s modal
                // loop nested there could never run the main-actor tasks that give the keys back.
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated { NSApp.terminate(nil) }
                }
            }
            source.resume()
            signalSources.append(source)
        }

        // Input Monitoring may be granted while running: upgrade the Caps Lock monitor to the tap.
        for name in [NSApplication.didBecomeActiveNotification, NSMenu.didBeginTrackingNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.capsLockHUD.retryTapIfNeeded() }
            }
        }
    }

    private var signalSources: [DispatchSourceSignal] = []

    private var shutdownTask: Task<Void, Never>?
    private var didReplyToTerminate = false

    /// Starts giving the keys back once; later calls return the same task.
    private func beginShutdown() -> Task<Void, Never>? {
        guard let controller = deviceController else { return nil }
        if shutdownTask == nil {
            shutdownTask = Task { @MainActor in await controller.shutdown() }
        }
        return shutdownTask
    }

    /// Never cancels: cancelling here would also cancel a logout, restart or shutdown.
    /// `.terminateLater` runs the loop in the modal panel mode, which is one of the common
    /// modes the HID manager is scheduled in, so the un-divert replies still arrive.
    /// Launching the app again (Spotlight, Finder, `open`) opens Settings; this is the way in while the icon is hidden.
    /// MenuBarLabel is not rendered then, so trigger the app menu's "Settings…" item instead of `openSettings`.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.activate()
        if !openSettingsWindow() { log.error("Settings menu item not found") }
        return false
    }

    /// Triggers the app menu's "Settings…" item; false when the menu has no such item (yet).
    @discardableResult
    private func openSettingsWindow() -> Bool {
        guard let item = Self.settingsMenuItem(in: NSApp.mainMenu), let menu = item.menu else { return false }
        menu.performActionForItem(at: menu.index(of: item))
        return true
    }

    private static func settingsMenuItem(in menu: NSMenu?) -> NSMenuItem? {
        for item in menu?.items ?? [] {
            if item.keyEquivalent == ",", item.keyEquivalentModifierMask == .command { return item }
            if let found = settingsMenuItem(in: item.submenu) { return found }
        }
        return nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let shutdown = beginShutdown() else { return .terminateNow }
        Task { @MainActor in
            await shutdown.value
            self.replyToTerminate()
        }
        // A Timer in .common mode also fires inside the `.terminateLater` modal loop.
        let watchdog = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.didReplyToTerminate { log.error("giving keys back took over 2 s; quitting anyway") }
                self.replyToTerminate()
            }
        }
        RunLoop.main.add(watchdog, forMode: .common)
        return .terminateLater
    }

    private func replyToTerminate() {
        guard !didReplyToTerminate else { return }
        didReplyToTerminate = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// Keeps `capsLockHUD.isEnabled` in step with the Settings toggle.
    private func trackCapsLockSetting() {
        withObservationTracking {
            _ = state.capsLockHUDEnabled
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.capsLockHUD.isEnabled = self.state.capsLockHUDEnabled
                self.trackCapsLockSetting()
            }
        }
    }

    // MARK: Snapshots

    private func renderSnapshots(to dir: URL) {
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            for tab in SettingsTab.allCases {
                let view = SettingsTabContent(tab: tab)
                    .environment(state)
                    .frame(width: 560)
                    .background(Color(nsColor: .windowBackgroundColor))
                SnapshotRenderer.render(view, dark: dark,
                                        to: dir.appendingPathComponent("settings-\(tab.rawValue)-\(mode).png"))
            }
            let menu = MenuPreview()
                .environment(state)
                .padding(20)
                .background(Color(nsColor: .windowBackgroundColor))
            SnapshotRenderer.render(menu, dark: dark, to: dir.appendingPathComponent("menu-\(mode).png"))
            let label = MenuBarLabel()
                .environment(state)
                .padding(8)
                .background(Color(nsColor: .windowBackgroundColor))
            SnapshotRenderer.render(label, dark: dark, to: dir.appendingPathComponent("menubar-\(mode).png"))
            LevelHUD.renderSnapshot(level: state.backlightLevel, count: state.backlightLevelCount, dark: dark,
                                    to: dir.appendingPathComponent("level-hud-\(mode).png"))
        }
        log.info("snapshots written to \(dir.path, privacy: .public)")
    }
}
