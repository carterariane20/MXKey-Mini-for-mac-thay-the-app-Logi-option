import AppKit
import ApplicationServices
import OSLog
import SwiftUI

private let log = Logger(subsystem: "com.huytam.mxkeymini", category: "capslock")

private struct CapsLockHUDView: View {
    let isOn: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: isOn ? "capslock.fill" : "capslock")
                .font(.system(size: 76, weight: .regular))
                .foregroundStyle(.primary.opacity(isOn ? 0.9 : 0.55))
            Text(isOn ? "Caps Lock: Bật" : "Caps Lock: Tắt")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.85))
        }
        .frame(width: HUDMetrics.size, height: HUDMetrics.size)
    }
}

@MainActor
final class CapsLockHUD {
    var isEnabled: Bool = true
    private(set) var isTapActive = false

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var globalMonitor: Any?
    private var lastState = false

    private let presenter = HUDPresenter.shared

    func start() {
        guard tap == nil, globalMonitor == nil else { return }
        lastState = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)

        let mask = CGEventMask(1) << CGEventType.flagsChanged.rawValue
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let hud = Unmanaged<CapsLockHUD>.fromOpaque(refcon).takeUnretainedValue()
            let flags = event.flags
            // The tap source is on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated {
                switch type {
                case .tapDisabledByTimeout, .tapDisabledByUserInput:
                    log.error("event tap disabled (\(type.rawValue)), re-enabling")
                    if let port = hud.tap { CGEvent.tapEnable(tap: port, enable: true) }
                case .flagsChanged:
                    hud.handle(capsOn: flags.contains(.maskAlphaShift))
                default:
                    break
                }
            }
            return Unmanaged.passUnretained(event)
        }

        if let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        {
            tap = port
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            tapSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            isTapActive = true
            log.info("event tap active")
        } else {
            isTapActive = false
            log.error("event tap not created (Input Monitoring not granted?), using NSEvent global monitor")
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                let on = event.modifierFlags.contains(.capsLock)
                MainActor.assumeIsolated { self?.handle(capsOn: on) }
            }
        }
    }

    /// Input Monitoring may have been granted after launch: swap the global monitor for the tap.
    func retryTapIfNeeded() {
        guard !isTapActive, let monitor = globalMonitor else { return }
        NSEvent.removeMonitor(monitor)
        globalMonitor = nil
        start()
    }

    func stop() {
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        tap = nil
        tapSource = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = nil
        isTapActive = false
        presenter.hideNow()
    }

    private func handle(capsOn: Bool) {
        guard capsOn != lastState else { return }
        lastState = capsOn
        log.info("\(capsOn ? "capslock on" : "capslock off", privacy: .public)")
        guard isEnabled else { return }
        show(isOn: capsOn)
    }

    func show(isOn: Bool) {
        presenter.show(CapsLockHUDView(isOn: isOn))
        log.info("hud shown")
    }

    // MARK: Debug

    private static let demoHUD = CapsLockHUD()

    /// Shows the HUD once, for screenshots.
    static func demo(_ isOn: Bool) {
        demoHUD.show(isOn: isOn)
    }

    /// Runs `demo` when `MXKEY_HUD_DEMO=on|off` is set in the environment.
    static func demoIfRequested() {
        switch ProcessInfo.processInfo.environment["MXKEY_HUD_DEMO"] {
        case "on": demo(true)
        case "off": demo(false)
        default: break
        }
    }

    /// Renders the HUD content to PNG without a window.
    static func renderSnapshot(isOn: Bool, dark: Bool, to url: URL) {
        HUDPresenter.renderSnapshot(CapsLockHUDView(isOn: isOn), dark: dark, to: url)
    }
}
