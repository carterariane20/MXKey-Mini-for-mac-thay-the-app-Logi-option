import SwiftUI

private struct LevelHUDView: View {
    /// One segment per step above 0 (count - 1 segments); level 0 or -1 (off) lights none.
    let level: Int
    let count: Int

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "light.max")
                .font(.system(size: 76, weight: .regular))
                .foregroundStyle(.primary.opacity(level > 0 ? 0.9 : 0.55))
            HStack(spacing: 3) {
                ForEach(0..<max(count - 1, 1), id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(index < level ? Color.primary.opacity(0.9) : Color.primary.opacity(0.22))
                        .frame(width: 13, height: 7)
                }
            }
        }
        .frame(width: HUDMetrics.size, height: HUDMetrics.size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Đèn nền bàn phím")
        .accessibilityValue(level >= 0 ? "mức \(level) trên \(count - 1)" : "tắt")
    }
}

/// Backlight-level HUD, same panel as the Caps Lock HUD.
@MainActor
final class LevelHUD {
    private let presenter = HUDPresenter.shared

    /// `level` 0…count-1, or -1 when the backlight is off.
    func show(level: Int, count: Int = 8) {
        presenter.show(LevelHUDView(level: level, count: count))
    }

    static func renderSnapshot(level: Int, count: Int, dark: Bool, to url: URL) {
        HUDPresenter.renderSnapshot(LevelHUDView(level: level, count: count), dark: dark, to: url)
    }
}
