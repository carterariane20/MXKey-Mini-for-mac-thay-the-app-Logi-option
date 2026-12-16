import AppKit
import SwiftUI

/// Strings shared by the real menu and the snapshot preview.
extension AppState {
    var headerText: String {
        "\(deviceName) — \(isConnected ? "Đã kết nối" : "Mất kết nối")"
    }

    var batteryText: String {
        guard let percent = batteryPercent else { return "Pin: chưa rõ" }
        return "Pin: \(percent)%" + (isCharging ? " (đang sạc)" : "")
    }

    var backlightText: String {
        backlightEnabled
            ? "Đèn nền: mức \(backlightLevel)/\(backlightLevelCount - 1)"
            : "Đèn nền: tắt"
    }

    /// Battery SF Symbol that reflects the level.
    var batterySymbol: String {
        if isCharging { return "battery.100.bolt" }
        switch batteryPercent ?? 0 {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    /// Raising from off switches the backlight on.
    var canRaiseBacklight: Bool { isConnected && (!backlightEnabled || backlightLevel < backlightLevelCount - 1) }

    func raiseBacklight() {
        if backlightEnabled { setBacklightLevel(backlightLevel + 1) } else { setBacklightEnabled(true) }
    }

    static let logiOptionsWarning = "Logi Options+ đang chạy: phím có thể chạy 2 lần"

    /// Opens System Settings > Privacy & Security at `pane` (e.g. "Privacy_Accessibility").
    static func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Problems shown at the top of the menu.
    var menuWarnings: [String] {
        var warnings: [String] = []
        if let deviceProblem { warnings.append(deviceProblem) }
        if logiOptionsRunning { warnings.append(Self.logiOptionsWarning) }
        if !divertFailures.isEmpty { warnings.append("Có phím không gán được") }
        return warnings
    }
    var canLowerBacklight: Bool { isConnected && backlightEnabled && backlightLevel > 0 }
}

extension Notification.Name {
    static let mxkeyOpenSettings = Notification.Name("com.huytam.mxkeymini.openSettings")
}

/// MenuBarExtra labels render one image plus text reliably, so keyboard + battery
/// are drawn into a single template image.
struct MenuBarLabel: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: Self.composedIcon(battery: showsBattery ? state.batterySymbol : nil))
            if showsBattery, let percent = state.batteryPercent {
                Text("\(percent)%")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mxkeyOpenSettings)) { _ in
            SettingsWindowController.shared.show()
        }
    }

    private var showsBattery: Bool {
        state.showBatteryPercentInMenuBar && state.isConnected && state.batteryPercent != nil
    }

    static func composedIcon(battery: String?) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        func symbol(_ name: String) -> NSImage? {
            NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        }
        let parts = ["keyboard", battery].compactMap { $0 }.compactMap(symbol)
        let gap: CGFloat = 4
        let width = parts.reduce(0) { $0 + $1.size.width } + gap * CGFloat(max(parts.count - 1, 0))
        let height = parts.map(\.size.height).max() ?? 16
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for part in parts {
                part.draw(in: NSRect(x: x, y: (height - part.size.height) / 2,
                                     width: part.size.width, height: part.size.height))
                x += part.size.width + gap
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MXKey Mini"
        return image
    }
}

/// The menu bar panel: status card, warnings, and a glowing pill toolbar with a tooltip under it.
struct MenuBarContent: View {
    enum Item: Hashable {
        case fnLock, lowerBacklight, raiseBacklight, settings, hide
    }

    @Environment(AppState.self) private var state
    @State private var hovered: Item?
    @State private var panel = PanelWindow()
    /// Snapshots only: draw this item hovered.
    private let previewHover: Item?

    init(previewHover: Item? = nil) {
        self.previewHover = previewHover
        _hovered = State(initialValue: previewHover)
    }

    private var fnLockOn: Bool { state.fnLock ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            status
            if !state.menuWarnings.isEmpty || !state.hasAccessibility || !state.hasInputMonitoring {
                warnings
            }
            toolbar
        }
        .padding(12)
        .frame(width: 300)
        .background(Glow.window)
        .background(GlowWindowStyler { panel.window = $0 })
        .glowControls()
    }

    // MARK: Status

    private var status: some View {
        GlowCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .foregroundStyle(Glow.textSecondary)
                    Text(state.deviceName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Glow.text)
                    Spacer(minLength: 8)
                    Circle()
                        .fill(state.isConnected ? Glow.positive : Glow.coral)
                        .frame(width: 6, height: 6)
                        .shadow(color: state.isConnected ? Glow.positive : Glow.coral, radius: 3)
                    Text(state.isConnected ? "Đã kết nối" : "Mất kết nối")
                        .font(.system(size: 11))
                        .foregroundStyle(Glow.textSecondary)
                }
                HStack(spacing: 14) {
                    Label(batteryShort, systemImage: state.batterySymbol)
                    Label(backlightShort, systemImage: "light.max")
                }
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Glow.textSecondary)
                .labelStyle(GlowCompactLabelStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([state.headerText, state.batteryText, state.backlightText].joined(separator: ", "))
    }

    private var batteryShort: String {
        guard let percent = state.batteryPercent else { return "Pin: chưa rõ" }
        return "\(percent)%" + (state.isCharging ? " · đang sạc" : "")
    }

    private var backlightShort: String {
        state.backlightEnabled ? "Mức \(state.backlightLevel)/\(state.backlightLevelCount - 1)" : "Đèn nền tắt"
    }

    // MARK: Warnings

    private var warnings: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(state.menuWarnings, id: \.self) { warning in
                warningLine(warning)
            }
            if !state.hasAccessibility {
                permissionButton("Cần quyền Trợ năng…", pane: "Privacy_Accessibility")
            }
            if !state.hasInputMonitoring {
                permissionButton("Cần quyền Giám sát đầu vào…", pane: "Privacy_ListenEvent")
            }
        }
    }

    private func warningLine(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11))
            .foregroundStyle(Glow.warning)
            .labelStyle(GlowCompactLabelStyle())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Glow.coral.opacity(0.1)))
    }

    private func permissionButton(_ title: String, pane: String) -> some View {
        Button(title) { AppState.openPrivacyPane(pane) }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        VStack(spacing: 0) {
            GlowBar {
                Button { state.setFnLock(!fnLockOn) } label: {
                    cell(.fnLock, width: 56, isOn: fnLockOn) { GlowSwitch(isOn: fnLockOn) }
                }
                .disabled(!state.isConnected || state.fnLock == nil)
                .accessibilityAddTraits(.isToggle)

                Button { state.setBacklightLevel(state.backlightLevel - 1) } label: {
                    cell(.lowerBacklight) { symbol("minus") }
                }
                .disabled(!state.canLowerBacklight)

                Button { state.raiseBacklight() } label: {
                    cell(.raiseBacklight) { symbol("plus") }
                }
                .disabled(!state.canRaiseBacklight)

                Button {
                    SettingsWindowController.shared.show()
                    panel.close()
                } label: {
                    cell(.settings) { symbol("gearshape") }
                }
                .keyboardShortcut(",")

                // The app always runs in the background: this hides it from the menu bar, never quits.
                Button {
                    panel.close()
                    state.showMenuBarIcon = false
                } label: {
                    cell(.hide) { symbol("eye.slash") }
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

        }
        .overlayPreferenceValue(ToolbarAnchorKey.self) { anchors in
            GeometryReader { proxy in
                if let hovered, let anchor = anchors[hovered] {
                    let rect = proxy[anchor]
                    let width = proxy.size.width
                    GlowTooltip(text: tooltip(for: hovered))
                        .alignmentGuide(.leading) { d in -min(max(rect.midX - d.width / 2, 0), width - d.width) }
                        // Drawn over the content above the toolbar: no space is reserved for it.
                        .alignmentGuide(.top) { d in -(rect.minY - d.height - 6) }
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
        .animation(Glow.hoverAnimation, value: hovered)
    }

    private func cell<Content: View>(_ item: Item, width: CGFloat = 44, isOn: Bool = false,
                                     @ViewBuilder content: () -> Content) -> some View {
        GlowCell(isOn: isOn, width: width, height: Glow.barHeight, onHover: { inside in
            if inside { hovered = item } else if hovered == item { hovered = nil }
        }, content: content)
        .environment(\.glowForcedHover, previewHover == item)
        .anchorPreference(key: ToolbarAnchorKey.self, value: .bounds) { [item: $0] }
        .accessibilityLabel(tooltip(for: item))
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(Glow.text)
    }

    private func tooltip(for item: Item) -> String {
        let level = state.backlightEnabled ? "mức \(state.backlightLevel)/\(state.backlightLevelCount - 1)" : "đang tắt"
        switch item {
        case .fnLock: return state.fnLock.map { "Fn Lock: \($0 ? "bật" : "tắt")" } ?? "Fn Lock: chưa rõ"
        case .lowerBacklight: return "Giảm đèn nền · \(level)"
        case .raiseBacklight: return "Tăng đèn nền · \(level)"
        case .settings: return "Cài đặt… (⌘,)"
        case .hide: return "Ẩn khỏi thanh menu (mở lại app để hiện)"
        }
    }
}

/// Holds the panel's window so Settings/Quit can close it.
@MainActor
private final class PanelWindow {
    weak var window: NSWindow?

    func close() { window?.close() }
}

private struct ToolbarAnchorKey: PreferenceKey {
    static var defaultValue: [MenuBarContent.Item: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [MenuBarContent.Item: Anchor<CGRect>],
                       nextValue: () -> [MenuBarContent.Item: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Icon and text close together.
struct GlowCompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}
