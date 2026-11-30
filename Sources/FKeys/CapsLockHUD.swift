import AppKit
import ApplicationServices
import OSLog
import SwiftUI

private let log = Logger(subsystem: "com.huytam.fkeys", category: "capslock")

/// macOS 15 volume/brightness HUD: a 200x200 rounded translucent square,
/// centered horizontally, ~140 pt above the bottom edge of the screen.
/// (The top-right placement only arrives with macOS 26.)
private enum HUDMetrics {
    static let size: CGFloat = 200
    static let cornerRadius: CGFloat = 18
    static let bottomInset: CGFloat = 140
    static let fadeIn: TimeInterval = 0.12
    static let hold: TimeInterval = 1.2
    static let fadeOut: TimeInterval = 0.3
}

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

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CapsLockHUD {
    var isEnabled: Bool = true
    private(set) var isTapActive = false

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var globalMonitor: Any?
    private var lastState = false

    private var panel: HUDPanel?
    private var host: NSHostingView<CapsLockHUDView>?
    private var hideTask: Task<Void, Never>?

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

    func stop() {
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        tap = nil
        tapSource = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = nil
        isTapActive = false
        hideTask?.cancel()
        panel?.orderOut(nil)
    }

    private func handle(capsOn: Bool) {
        guard capsOn != lastState else { return }
        lastState = capsOn
        log.info("\(capsOn ? "capslock on" : "capslock off", privacy: .public)")
        guard isEnabled else { return }
        show(isOn: capsOn)
    }

    func show(isOn: Bool) {
        let panel = ensurePanel()
        host?.rootView = CapsLockHUDView(isOn: isOn)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.frame {
            panel.setFrameOrigin(NSPoint(
                x: frame.midX - HUDMetrics.size / 2,
                y: frame.minY + HUDMetrics.bottomInset))
        }

        hideTask?.cancel()
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = HUDMetrics.fadeIn
            panel.animator().alphaValue = 1
        }
        log.info("hud shown")

        hideTask = Task { [weak panel] in
            try? await Task.sleep(for: .seconds(HUDMetrics.hold))
            guard !Task.isCancelled, let panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = HUDMetrics.fadeOut
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    if panel.alphaValue == 0 { panel.orderOut(nil) }
                }
            })
        }
    }

    private func ensurePanel() -> HUDPanel {
        if let panel { return panel }
        let size = NSSize(width: HUDMetrics.size, height: HUDMetrics.size)
        let panel = HUDPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = HUDMetrics.cornerRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true

        let host = NSHostingView(rootView: CapsLockHUDView(isOn: false))
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        panel.contentView = effect

        self.panel = panel
        self.host = host
        return panel
    }

    // MARK: Debug

    private static let demoHUD = CapsLockHUD()

    /// Shows the HUD once, for screenshots.
    static func demo(_ isOn: Bool) {
        demoHUD.show(isOn: isOn)
    }

    /// Runs `demo` when `FKEYS_HUD_DEMO=on|off` is set in the environment.
    static func demoIfRequested() {
        switch ProcessInfo.processInfo.environment["FKEYS_HUD_DEMO"] {
        case "on": demo(true)
        case "off": demo(false)
        default: break
        }
    }

    /// Renders the HUD content to PNG without a window. Without a window there is no
    /// blur, so a flat approximation of the .hudWindow material is drawn underneath.
    static func renderSnapshot(isOn: Bool, dark: Bool, to url: URL) {
        let size = NSSize(width: HUDMetrics.size, height: HUDMetrics.size)
        let view = CapsLockHUDView(isOn: isOn)
            .background(dark ? Color(white: 0.16, opacity: 0.92) : Color(white: 0.93, opacity: 0.92))
            .clipShape(RoundedRectangle(cornerRadius: HUDMetrics.cornerRadius, style: .continuous))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: url)
    }
}
