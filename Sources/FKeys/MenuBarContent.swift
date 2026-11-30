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

    var canRaiseBacklight: Bool { isConnected && backlightEnabled && backlightLevel < backlightLevelCount - 1 }
    var canLowerBacklight: Bool { isConnected && backlightEnabled && backlightLevel > 0 }
}

struct MenuBarLabel: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "keyboard")
            if state.showBatteryPercentInMenuBar, state.isConnected, let percent = state.batteryPercent {
                Image(systemName: state.batterySymbol)
                Text("\(percent)%")
            }
        }
    }
}

struct MenuBarContent: View {
    @Environment(AppState.self) private var state
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text(state.headerText)
        Text(state.batteryText)

        Divider()

        Text(state.backlightText)
        Button("Tăng đèn nền") { state.setBacklightLevel(state.backlightLevel + 1) }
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
        Button("Thoát FKeys") { NSApp.terminate(nil) }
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
            row("Thoát FKeys", shortcut: "⌘Q")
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
