import AppKit
import SwiftUI

/// macOS 15 volume/brightness HUD: a 200x200 rounded translucent square,
/// centered horizontally, ~140 pt above the bottom edge of the screen.
/// (The top-right placement only arrives with macOS 26.)
enum HUDMetrics {
    static let size: CGFloat = 200
    static let cornerRadius: CGFloat = 18
    static let bottomInset: CGFloat = 140
    static let fadeIn: TimeInterval = 0.12
    static let hold: TimeInterval = 1.2
    static let fadeOut: TimeInterval = 0.3
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns one HUD panel: shows any SwiftUI content in the system HUD style, then fades it out.
@MainActor
final class HUDPresenter {
    /// One panel for every HUD, so a new HUD replaces the visible one.
    static let shared = HUDPresenter()

    private var panel: HUDPanel?
    private var host: NSHostingView<AnyView>?
    private var hideTask: Task<Void, Never>?

    func show<Content: View>(_ content: Content) {
        let panel = ensurePanel()
        host?.rootView = AnyView(content)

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

    func hideNow() {
        hideTask?.cancel()
        panel?.orderOut(nil)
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
        // The window shadow draws a thin rim around the HUD.
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        // `maskImage` shapes the window's blur; a layer corner radius leaves it square.
        effect.maskImage = NSImage(size: size, flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: HUDMetrics.cornerRadius, yRadius: HUDMetrics.cornerRadius).fill()
            return true
        }

        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        panel.contentView = effect

        self.panel = panel
        self.host = host
        return panel
    }

    /// Renders HUD content to PNG without a window. Without a window there is no
    /// blur, so a flat approximation of the .hudWindow material is drawn underneath.
    static func renderSnapshot<Content: View>(_ content: Content, dark: Bool, to url: URL) {
        let size = NSSize(width: HUDMetrics.size, height: HUDMetrics.size)
        let view = content
            .background(dark ? Color(white: 0.16, opacity: 0.92) : Color(white: 0.93, opacity: 0.92))
            .clipShape(RoundedRectangle(cornerRadius: HUDMetrics.cornerRadius, style: .continuous))
            .environment(\.colorScheme, dark ? .dark : .light)
        SnapshotRenderer.render(view, size: size, dark: dark, to: url)
    }
}

enum SnapshotRenderer {
    /// Renders a SwiftUI view to a PNG. `size` nil = the view's fitting size.
    @MainActor
    static func render<V: View>(_ view: V, size: NSSize? = nil, dark: Bool, to url: URL) {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: url)
    }

    /// Renders with SwiftUI's own rasterizer, which draws capsule strokes and blurs like the screen does
    /// (`cacheDisplay` adds stray edges to capsule borders). Pure SwiftUI views only.
    @MainActor
    static func renderSwiftUI<V: View>(_ view: V, dark: Bool, to url: URL) {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: url)
    }
}
