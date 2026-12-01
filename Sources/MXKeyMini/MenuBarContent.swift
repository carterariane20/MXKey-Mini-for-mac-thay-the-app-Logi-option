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
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: Self.composedIcon(battery: showsBattery ? state.batterySymbol : nil))
            if showsBattery, let percent = state.batteryPercent {
                Text("\(percent)%")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mxkeyOpenSettings)) { _ in
            NSApp.activate()
            openSettings()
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

struct MenuBarContent: View {
    @Environment(AppState.self) private var state
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text(state.headerText)
        Text(state.batteryText)
        ForEach(state.menuWarnings, id: \.self) { warning in
            Text("⚠︎ " + warning)
        }
        if !state.hasAccessibility {
            Button("Cần quyền Trợ năng…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        if !state.hasInputMonitoring {
            Button("Cần quyền Giám sát đầu vào…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                    NSWorkspace.shared.open(url)
                }
            }
        }

        Divider()

        Text(state.backlightText)
        Button("Tăng đèn nền") { state.raiseBacklight() }
            .disabled(!state.canRaiseBacklight)
        Button("Giảm đèn nền") { state.setBacklightLevel(state.backlightLevel - 1) }
            .disabled(!state.canLowerBacklight)

        Divider()

        Toggle("Fn Lock", isOn: Binding(
            get: { state.fnLock ?? false },
            set: { state.setFnLock($0) }))
            .disabled(!state.isConnected || state.fnLock == nil)

        Divider()

        Button("Cài đặt…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Thoát MXKey Mini") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// Flat stand-in for the NSMenu, used only for snapshots (SwiftUI cannot render a real menu offscreen).
struct MenuPreview: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(state.headerText, dim: true)
            row(state.batteryText, dim: true)
            divider
            row(state.backlightText, dim: true)
            row("Tăng đèn nền", dim: !state.canRaiseBacklight)
            row("Giảm đèn nền", dim: !state.canLowerBacklight)
            divider
            row("Fn Lock", check: state.fnLock == true, dim: !state.isConnected)
            divider
            row("Cài đặt…", shortcut: "⌘,")
            row("Thoát MXKey Mini", shortcut: "⌘Q")
        }
        .padding(6)
        .frame(width: 250)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
    }

    private var divider: some View {
        Divider().padding(.vertical, 5).padding(.horizontal, 6)
    }

    private func row(_ title: String, shortcut: String? = nil, check: Bool = false, dim: Bool = false) -> some View {
        HStack {
            Text(check ? "✓" : "").frame(width: 14)
            Text(title)
            Spacer()
            if let shortcut { Text(shortcut).foregroundStyle(.secondary) }
        }
        .foregroundStyle(dim ? .secondary : .primary)
        .padding(.horizontal, 6)
        .frame(height: 22)
    }
}
