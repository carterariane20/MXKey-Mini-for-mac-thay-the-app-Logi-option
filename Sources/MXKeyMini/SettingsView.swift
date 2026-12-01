import AppKit
import MXKeyKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case keys, backlight, battery, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keys: "Phím"
        case .backlight: "Đèn nền"
        case .battery: "Pin"
        case .general: "Chung"
        }
    }

    var symbol: String {
        switch self {
        case .keys: "keyboard"
        case .backlight: "light.max"
        case .battery: "battery.75"
        case .general: "gearshape"
        }
    }
}

/// Grouped-form footer: leading, secondary, like a native Settings pane.
private struct SettingsFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Glow.textSecondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private let settingsWidth: CGFloat = 560

struct SettingsView: View {
    @State private var tab: SettingsTab
    /// Window title: a plain NSWindow does not take `navigationTitle`.
    private let onTitle: ((String) -> Void)?

    init(initialTab: SettingsTab = .keys, onTitle: ((String) -> Void)? = nil) {
        _tab = State(initialValue: initialTab)
        self.onTitle = onTitle
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTabBar(selection: $tab)
                .padding(.top, 8)
            // All tabs are laid out (only the current one shown), so the window keeps the tallest
            // tab's height and does not jump when switching; tabs cross-fade.
            ZStack(alignment: .top) {
                ForEach(SettingsTab.allCases) { item in
                    let current = item == tab
                    SettingsTabContent(tab: item)
                        .opacity(current ? 1 : 0)
                        .allowsHitTesting(current)
                        .accessibilityHidden(!current)
                }
            }
        }
        .frame(width: settingsWidth)
        .background(Glow.window)
        .background(GlowWindowStyler())
        .onChange(of: tab, initial: true) { onTitle?(tab.title) }
        .glowControls()
    }
}

/// The tabs as a glowing pill toolbar: hover glows blue, the current tab glows coral.
private struct SettingsTabBar: View {
    @Binding var selection: SettingsTab
    /// The coral selection glow is one view that slides from the old tab to the new one.
    @Namespace private var glow

    var body: some View {
        GlowBar {
            ForEach(SettingsTab.allCases) { tab in
                let selected = tab == selection
                Button { withAnimation(Glow.slideAnimation) { selection = tab } } label: {
                    GlowCell(width: 104, height: Glow.barHeight, hoverGlow: !selected) {
                        HStack(spacing: 6) {
                            Image(systemName: tab.symbol)
                            Text(tab.title)
                        }
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Glow.text : Glow.textSecondary)
                    }
                    .background {
                        if selected {
                            GlowLayer(color: Glow.coral)
                                .matchedGeometryEffect(id: "selection", in: glow)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct SettingsTabContent: View {
    let tab: SettingsTab

    var body: some View {
        Group {
            switch tab {
            case .keys: KeysSettings()
            case .backlight: BacklightSettings()
            case .battery: BatterySettings()
            case .general: GeneralSettings()
            }
        }
        .padding(Glow.gutter)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shown at the top of tabs whose controls need the keyboard.
private struct DisconnectedNotice: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if !state.isConnected || state.deviceProblem != nil || state.logiOptionsRunning {
            GlowSection {
                if let problem = state.deviceProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Glow.warning)
                } else if !state.isConnected {
                    Label("Chưa kết nối bàn phím. Các điều khiển bàn phím bị tắt cho đến khi kết nối lại.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Glow.warning)
                }
                if state.logiOptionsRunning {
                    Label(AppState.logiOptionsWarning, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Glow.warning)
                }
            }
        }
    }
}

// MARK: - Keys

private struct KeysSettings: View {
    @Environment(AppState.self) private var state
    @State private var selected: UInt16 = MXKeysMini.keys[0].cid

    private var key: PhysicalKey { MXKeysMini.keys.first { $0.cid == selected } ?? MXKeysMini.keys[0] }

    var body: some View {
        GlowForm {
            DisconnectedNotice()

            GlowSection(header: "Chọn phím để gán chức năng") {
                HStack(spacing: 4) {
                    ForEach(MXKeysMini.keys) { physical in
                        KeyCap(key: physical, isSelected: physical.cid == selected) { selected = physical.cid }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            GlowSection(header: keyTitle(key)) {
                KeyActionEditor(key: key)
                    .id(key.cid)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsFooter("Mặc định: \(key.defaultAction.displayName)")
                    if state.divertFailures.contains(key.cid) {
                        Label("Không gán được: bàn phím không nhận lệnh chuyển phím này.",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(Glow.warning)
                    }
                }
            }

            GlowSection {
                Toggle("Fn Lock", isOn: Binding(
                    get: { state.fnLock ?? false },
                    set: { state.setFnLock($0) }))
                    .disabled(!state.isConnected || state.fnLock == nil)
            } footer: {
                SettingsFooter("Gửi F1–F12 không cần giữ Fn; chức năng in trên phím chuyển sang Fn + phím.")
            }

            GlowSection {
                Button("Khôi phục mặc định", role: .destructive) { state.resetKeyMap() }
                    .disabled(state.keyMap == .defaults)
            }
        }
    }

    private func keyTitle(_ key: PhysicalKey) -> String { key.title }
}

extension PhysicalKey {
    /// "Phím F4", or a name for the unlabeled keys; also the VoiceOver label.
    var title: String {
        if !label.isEmpty { return "Phím \(label)" }
        return symbol == "moon" ? "Phím mặt trăng" : "Phím tăng âm lượng"
    }
}

private struct KeyCap: View {
    @Environment(AppState.self) private var state
    let key: PhysicalKey
    let isSelected: Bool
    let action: () -> Void

    private var failed: Bool { state.divertFailures.contains(key.cid) }

    var body: some View {
        Button(action: action) {
            GlowCell(isOn: isSelected, width: 40, height: 50, chrome: 8) {
                VStack(spacing: 3) {
                    Image(systemName: key.symbol)
                        .font(.system(size: 15))
                        .frame(height: 18)
                    Text(key.label.isEmpty ? " " : key.label)
                        .font(.system(size: 10, weight: .medium))
                }
                .overlay(alignment: .topTrailing) {
                    if failed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Glow.warning)
                            .offset(x: 10, y: -4)
                    }
                }
                .foregroundStyle(isSelected ? Color.white : Glow.text)
            }
        }
        .buttonStyle(.plain)
        .help(failed ? "Không gán được" : state.keyMap.action(for: key.cid).displayName)
        .accessibilityLabel(key.title)
        .accessibilityValue(state.keyMap.action(for: key.cid).displayName + (failed ? ", không gán được" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Picker for one key's action, plus the extra row an action with a parameter needs.
private struct KeyActionEditor: View {
    @Environment(AppState.self) private var state
    let key: PhysicalKey
    @State private var recordingShortcut = false

    // Picker tags: 0..<n built-in action, then the three parameterized kinds.
    private static let builtIns = KeyAction.builtInChoices
    private static let functionKeyTag = builtIns.count
    private static let appTag = builtIns.count + 1
    private static let shortcutTag = builtIns.count + 2

    private static let options: [GlowMenuPicker<Int>.Option] =
        builtIns.enumerated().map { .init(title: $1.displayName, value: $0) } + [
            .separator,
            .init(title: "Phím F…", value: functionKeyTag),
            .init(title: "Mở app…", value: appTag),
            .init(title: "Phím tắt…", value: shortcutTag),
        ]

    private var current: KeyAction { state.keyMap.action(for: key.cid) }

    private var currentTag: Int {
        switch current {
        case .functionKey: Self.functionKeyTag
        case .openApp: Self.appTag
        case .shortcut: Self.shortcutTag
        default: Self.builtIns.firstIndex(of: current) ?? 0
        }
    }

    var body: some View {
        if key.cid == MXKeysMini.moonCID {
            LabeledContent("Chức năng") {
                GlowMenuPicker(label: "Chức năng",
                               options: KeyAction.moonKeyChoices.map {
                                   .init(title: $0 == .sleep ? "Ngủ" : $0.displayName, value: $0)
                               },
                               selection: current) { state.setAction($0, for: key.cid) }
            }
        } else {
            fullEditor
        }
    }

    @ViewBuilder private var fullEditor: some View {
        LabeledContent("Chức năng") {
            GlowMenuPicker(label: "Chức năng", options: Self.options, selection: currentTag) { choose($0) }
        }

        switch current {
        case .functionKey(let number):
            LabeledContent("Số phím F") {
                HStack(spacing: 10) {
                    Text("F\(number)").monospacedDigit()
                    GlowStepper(label: "Số phím F", value: Binding(
                        get: { number },
                        set: { state.setAction(.functionKey(number: $0), for: key.cid) }), range: 1...12)
                }
            }
        case .openApp(let path):
            LabeledContent("Ứng dụng") {
                HStack {
                    Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                        .foregroundStyle(Glow.textSecondary)
                    Button("Chọn app khác…") { pickApp() }
                }
            }
        default:
            EmptyView()
        }

        if recordingShortcut || current.isShortcut {
            LabeledContent("Phím tắt") {
                ShortcutRecorder(current: current, isRecording: $recordingShortcut) { code, mods in
                    state.setAction(.shortcut(keyCode: code, modifiers: mods), for: key.cid)
                }
            }
        }
    }

    private func choose(_ tag: Int) {
        recordingShortcut = false
        switch tag {
        case Self.functionKeyTag:
            if case .functionKey = current { return }
            state.setAction(.functionKey(number: 1), for: key.cid)
        case Self.appTag: pickApp()
        case Self.shortcutTag: recordingShortcut = true
        default: state.setAction(Self.builtIns[tag], for: key.cid)
        }
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.title = "Chọn ứng dụng"
        panel.prompt = "Chọn"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            state.setAction(.openApp(path: url.path), for: key.cid)
        }
    }
}

private extension KeyAction {
    var isShortcut: Bool {
        if case .shortcut = self { return true }
        return false
    }
}

/// Click, then press a key combination. Esc cancels.
private struct ShortcutRecorder: View {
    let current: KeyAction
    @Binding var isRecording: Bool
    let onRecord: (UInt16, UInt64) -> Void
    @State private var monitor: Any?

    var body: some View {
        Button(title) { isRecording ? stop() : start() }
            .buttonStyle(GlowButtonStyle(isOn: isRecording))
            .help("Bấm rồi nhấn tổ hợp phím mới. Esc để hủy.")
            .onAppear { if isRecording { start() } }
            .onChange(of: isRecording) { _, recording in
                if recording { start() } else { removeMonitor() }
            }
            .onDisappear(perform: stop)
    }

    private var title: String {
        if isRecording { return "Nhấn tổ hợp phím…" }
        if case .shortcut(let code, let mods) = current {
            return KeyAction.shortcut(keyCode: code, modifiers: mods).displayName
                .replacingOccurrences(of: "Phím tắt: ", with: "")
        }
        return "Nhấn để ghi"
    }

    private func start() {
        guard monitor == nil else { return }
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                stop()
                return nil
            }
            let mask: NSEvent.ModifierFlags = [.shift, .control, .option, .command]
            // NSEvent and CGEventFlags use the same bits for these four modifiers.
            onRecord(event.keyCode, UInt64(event.modifierFlags.intersection(mask).rawValue))
            stop()
            return nil
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func stop() {
        isRecording = false
        removeMonitor()
    }
}

// MARK: - Backlight

private struct BacklightSettings: View {
    @Environment(AppState.self) private var state
    /// Slider position while dragging; written to the keyboard (NVRAM) only on release.
    @State private var draftIndex: Double?

    private var deviceIndex: Double {
        Double(AppState.litSecondsSteps.firstIndex { $0 >= state.backlightLitSeconds }
            ?? AppState.litSecondsSteps.count - 1)
    }

    private var stepIndex: Binding<Double> {
        Binding(get: { draftIndex ?? deviceIndex }, set: { draftIndex = $0 })
    }

    private var shownSeconds: Int {
        draftIndex.map { AppState.litSecondsSteps[Int($0)] } ?? state.backlightLitSeconds
    }

    private func commitSlider(editing: Bool) {
        guard !editing, let index = draftIndex else { return }
        draftIndex = nil
        state.setBacklightLitSeconds(AppState.litSecondsSteps[Int(index)])
    }

    var body: some View {
        GlowForm {
            DisconnectedNotice()

            GlowSection {
                LabeledContent("Độ sáng") {
                    GlowSegmented(label: "Độ sáng", count: state.backlightLevelCount,
                                  selection: state.backlightLevel) { state.setBacklightLevel($0) }
                }

                LabeledContent("Thời gian sáng sau khi rút tay") {
                    HStack {
                        GlowSlider(value: stepIndex, range: 0...Double(AppState.litSecondsSteps.count - 1), step: 1,
                                   onEditingChanged: commitSlider)
                            .frame(width: 180)
                            .accessibilityLabel("Thời gian sáng sau khi rút tay")
                            .accessibilityValue(Self.spoken(seconds: shownSeconds))
                        Text(Self.format(seconds: shownSeconds))
                            .monospacedDigit()
                            .foregroundStyle(Glow.textSecondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .disabled(!state.backlightEnabled)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsFooter("Lưu trong bàn phím, áp dụng cho mọi máy.")
                    SettingsFooter("Bàn phím không có cảm biến ánh sáng nên không tự chỉnh độ sáng.")
                }
            }
            .disabled(!state.isConnected)

            GlowSection {
                Toggle("Tiết kiệm pin", isOn: Binding(
                    get: { state.backlightPowerSave }, set: { state.setBacklightPowerSave($0) }))
            } footer: {
                SettingsFooter("Tắt đèn khi pin dưới \(state.lowBatteryThreshold)%")
            }
            .disabled(!state.isConnected)
        }
    }

    static func format(seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : "\(seconds / 60) ph"
    }

    static func spoken(seconds: Int) -> String {
        seconds < 60 ? "\(seconds) giây" : "\(seconds / 60) phút"
    }
}

// MARK: - Battery

private struct BatterySettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        GlowForm {
            DisconnectedNotice()

            GlowSection {
                LabeledContent("Mức pin") {
                    Label(state.batteryPercent.map { "\($0)%" } ?? "Chưa rõ", systemImage: state.batterySymbol)
                }
                LabeledContent("Trạng thái", value: state.isCharging ? "Đang sạc" : "Không sạc")
            }

            GlowSection {
                LabeledContent("Nhắc khi pin dưới") {
                    HStack(spacing: 10) {
                        Text("\(state.lowBatteryThreshold)%")
                            .monospacedDigit()
                            .foregroundStyle(Glow.textSecondary)
                        GlowStepper(label: "Nhắc khi pin dưới", value: $state.lowBatteryThreshold,
                                    range: 5...50, step: 5)
                    }
                }
                Toggle("Hiện % trên thanh menu", isOn: $state.showBatteryPercentInMenuBar)
            } footer: {
                if state.notificationsDenied {
                    HStack {
                        Label("Thông báo của MXKey Mini đang bị tắt nên sẽ không có nhắc pin yếu.",
                              systemImage: "bell.slash")
                            .font(.system(size: 12))
                            .foregroundStyle(Glow.textSecondary)
                        Spacer()
                        Button("Mở Thông báo") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.huytam.mxkeymini") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        GlowForm {
            GlowSection {
                Toggle("Hiện thông báo Caps Lock", isOn: $state.capsLockHUDEnabled)
            }

            GlowSection {
                Toggle("Hiện biểu tượng trên thanh menu", isOn: $state.showMenuBarIcon)
            } footer: {
                SettingsFooter("Khi ẩn, mở lại MXKey Mini (Spotlight, Launchpad hoặc Finder) để mở cài đặt.")
            }

            GlowSection {
                Toggle("Hiện cửa sổ cài đặt khi mở app", isOn: $state.showSettingsOnLaunch)
            } footer: {
                SettingsFooter("Bật: mỗi lần app khởi động (kể cả lúc đăng nhập) cửa sổ cài đặt tự hiện. Tắt: app chạy ngầm.")
            }

            GlowSection(header: "Quyền truy cập") {
                PermissionRow(title: "Trợ năng", detail: "Gửi phím tắt và điều khiển hệ thống",
                              granted: state.hasAccessibility, pane: "Privacy_Accessibility")
                PermissionRow(title: "Giám sát đầu vào", detail: "Nhận phím từ bàn phím và Caps Lock",
                              granted: state.hasInputMonitoring, pane: "Privacy_ListenEvent")
            }

            GlowSection(header: "Giới thiệu") {
                LabeledContent("MXKey Mini", value: "Phiên bản \(Self.version)")
            } footer: {
                SettingsFooter("Thay thế Logi Options+ cho bàn phím MX Keys Mini.")
            }
        }
        .onAppear { state.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshPermissions()
        }
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let pane: String

    var body: some View {
        LabeledContent {
            HStack {
                if granted {
                    Label("Đã cấp", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Glow.positive)
                } else {
                    Label("Chưa cấp", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Glow.warning)
                }
                Button("Mở Cài đặt hệ thống") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.system(size: 12)).foregroundStyle(Glow.textSecondary)
            }
        }
    }
}
