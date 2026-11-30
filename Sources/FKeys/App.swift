import AppKit
import FKeysKit
import OSLog
import SwiftUI

private let log = Logger(subsystem: "com.huytam.fkeys", category: "app")

@main
struct FKeysApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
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
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    let capsLockHUD = CapsLockHUD()
    let levelHUD = LevelHUD()
    private var deviceController: DeviceController?

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override init() {
        super.init()
        if environment["FKEYS_SAMPLE"] == "1" || environment["FKEYS_SNAPSHOT"] != nil {
            state.applySampleData()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let dir = environment["FKEYS_SNAPSHOT"] {
            renderSnapshots(to: URL(fileURLWithPath: dir, isDirectory: true))
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)

        capsLockHUD.isEnabled = state.capsLockHUDEnabled
        capsLockHUD.start()
        trackCapsLockSetting()
        CapsLockHUD.demoIfRequested()

        if environment["FKEYS_OPEN_SETTINGS"] == "1" {
            // MenuBarLabel owns `openSettings` and listens for this.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                NotificationCenter.default.post(name: .fkeysOpenSettings, object: nil)
            }
        }

        // MARK: Device wiring (main session)
        // Sample mode shows fake data only; never touch the real keyboard there.
        if environment["FKEYS_SAMPLE"] != "1" {
            let controller = DeviceController(state: state, levelHUD: levelHUD)
            controller.start()
            deviceController = controller
        }

        // `kill` / logout send SIGTERM: quit through NSApp so the keys are given back.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            NSApp.terminate(nil)
        }
        source.resume()
        termSignalSource = source
    }

    private var termSignalSource: DispatchSourceSignal?

    /// Set once the keys have been given back (or the 2 s limit passed); the next terminate proceeds.
    private var readyToQuit = false
    private var isQuitting = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !readyToQuit, let controller = deviceController else { return .terminateNow }
        // Not .terminateLater: AppKit then runs the loop in a modal mode where the HID replies
        // needed to give the keys back are not delivered. Cancel, restore, then quit again.
        guard !isQuitting else { return .terminateCancel }
        isQuitting = true
        Task { @MainActor in
            await controller.shutdown()
            self.finishQuit()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            self.finishQuit()
        }
        return .terminateCancel
    }

    private func finishQuit() {
        guard !readyToQuit else { return }
        readyToQuit = true
        NSApp.terminate(nil)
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
