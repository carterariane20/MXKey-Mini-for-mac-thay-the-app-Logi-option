import AppKit
import Darwin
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
        .menuBarExtraStyle(.window)
        .commands {
            // The app never quits from the UI (it must keep running): ⌘Q only closes the window.
            // Logout, restart and `kill` still quit through applicationShouldTerminate.
            CommandGroup(replacing: .appTermination) {
                Button("Đóng cửa sổ") { NSApp.keyWindow?.close() }
                    .keyboardShortcut("q")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Cài đặt…") { SettingsWindowController.shared.show() }
                    .keyboardShortcut(",")
            }
        }
    }
}

/// Settings lives in a plain NSWindow made on demand and released on close, so the SwiftUI
/// view tree (and its memory) only exists while the window is open.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    var state: AppState?

    private var window: NSWindow?

    func show() {
        NSApp.activate()
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let state else { return }
        let controller = NSHostingController(rootView: SettingsView(onTitle: { [weak self] in self?.window?.title = $0 }).environment(state))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.title = SettingsTab.keys.title
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        window.delegate = nil
        window.contentViewController = nil
        self.window = nil
        // Give the freed SwiftUI pages back to the system once the window is gone.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            malloc_zone_pressure_relief(nil, 0)
        }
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
        SettingsWindowController.shared.state = state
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
            // MenuBarLabel listens for this and opens Settings.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                NotificationCenter.default.post(name: .mxkeyOpenSettings, object: nil)
            }
        }

        if environment["MXKEY_SAMPLE"] != "1" {
            state.ensureLaunchAtLogin()
        }

        if state.showSettingsOnLaunch {
            SettingsWindowController.shared.show()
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
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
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
        func png(_ name: String) -> URL { dir.appendingPathComponent(name + ".png") }

        // Settings and the panel are always dark.
        for tab in SettingsTab.allCases {
            SnapshotRenderer.renderSwiftUI(SettingsView(initialTab: tab).environment(state), dark: true,
                                    to: png("settings-\(tab.rawValue)"))
        }
        SnapshotRenderer.renderSwiftUI(MenuBarContent().environment(state), dark: true, to: png("menu"))
        SnapshotRenderer.renderSwiftUI(MenuBarContent(previewHover: .lowerBacklight).environment(state), dark: true,
                                to: png("menu-hover-lower"))
        SnapshotRenderer.renderSwiftUI(MenuBarContent(previewHover: .fnLock).environment(state), dark: true,
                                to: png("menu-hover-fnlock-off"))
        state.fnLock = true
        SnapshotRenderer.renderSwiftUI(MenuBarContent(previewHover: .fnLock).environment(state), dark: true,
                                to: png("menu-fnlock-on"))
        state.fnLock = false
        state.isConnected = false
        state.logiOptionsRunning = true
        SnapshotRenderer.renderSwiftUI(MenuBarContent().environment(state), dark: true, to: png("menu-disconnected"))
        SnapshotRenderer.renderSwiftUI(SettingsView(initialTab: .backlight).environment(state), dark: true,
                                       to: png("settings-backlight-disconnected"))
        state.isConnected = true
        state.logiOptionsRunning = false
        SnapshotRenderer.renderSwiftUI(GlowGallery(), dark: true, to: png("glow-gallery"))

        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            let label = MenuBarLabel()
                .environment(state)
                .padding(8)
                .background(Color(nsColor: .windowBackgroundColor))
            SnapshotRenderer.render(label, dark: dark, to: png("menubar-\(mode)"))
            LevelHUD.renderSnapshot(level: state.backlightLevel, count: state.backlightLevelCount, dark: dark,
                                    to: png("level-hud-\(mode)"))
        }
        log.info("snapshots written to \(dir.path, privacy: .public)")
    }
}
