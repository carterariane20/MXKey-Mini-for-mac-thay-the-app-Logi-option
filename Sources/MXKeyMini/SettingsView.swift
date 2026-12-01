import AppKit
import MXKeyKit
import ServiceManagement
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
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private let settingsWidth: CGFloat = 560

struct SettingsView: View {
    var body: some View {
        TabView {
            ForEach(SettingsTab.allCases) { tab in
                SettingsTabContent(tab: tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
            }
        }
        .frame(width: settingsWidth)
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
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shown at the top of tabs whose controls need the keyboard.
private struct DisconnectedNotice: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if !state.isConnected || state.deviceProblem != nil || state.logiOptionsRunning {
            Section {
                if let problem = state.deviceProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                } else if !state.isConnected {
                    Label("Chưa kết nối bàn phím. Các điều khiển bàn phím bị tắt cho đến khi kết nối lại.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                if state.logiOptionsRunning {
                    Label(AppState.logiOptionsWarning, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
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
        Form {
            DisconnectedNotice()

            Section {
                HStack(spacing: 4) {
                    ForEach(MXKeysMini.keys) { physical in
                        KeyCap(key: physical, isSelected: physical.cid == selected) { selected = physical.cid }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            } header: {
                Text("Chọn phím để gán chức năng")
            }

            Section {
                KeyActionEditor(key: key)
                    .id(key.cid)
            } header: {
                Text(keyTitle(key))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsFooter("Mặc định: \(key.defaultAction.displayName)")
                    if state.divertFailures.contains(key.cid) {
                        Label("Không gán được: bàn phím không nhận lệnh chuyển phím này.",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section {
                Toggle("Fn Lock", isOn: Binding(
                    get: { state.fnLock ?? false },
                    set: { state.setFnLock($0) }))
                    .disabled(!state.isConnected || state.fnLock == nil)
            } footer: {
                SettingsFooter("Gửi F1–F12 không cần giữ Fn; chức năng in trên phím chuyển sang Fn + phím.")
            }

            Section {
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
                        .foregroundStyle(.orange)
                        .offset(x: 10, y: -4)
                }
            }
            .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .frame(width: 38, height: 46)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary)))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(.separator, lineWidth: isSelected ? 0 : 0.5))
            .contentShape(Rectangle())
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
        Picker("Chức năng", selection: Binding(get: { currentTag }, set: { choose($0) })) {
            ForEach(Array(Self.builtIns.enumerated()), id: \.offset) { index, action in
                Text(action.displayName).tag(index)
            }
            Divider()
            Text("Phím F…").tag(Self.functionKeyTag)
            Text("Mở app…").tag(Self.appTag)
            Text("Phím tắt…").tag(Self.shortcutTag)
        }

        switch current {
        case .functionKey(let number):
            Stepper(value: Binding(
                get: { number },
                set: { state.setAction(.functionKey(number: $0), for: key.cid) }), in: 1...12) {
                LabeledContent("Số phím F", value: "F\(number)")
            }
        case .openApp(let path):
            LabeledContent("Ứng dụng") {
                HStack {
                    Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                        .foregroundStyle(.secondary)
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
        Form {
            DisconnectedNotice()

            Section {
                Toggle("Bật đèn nền", isOn: Binding(
                    get: { state.backlightEnabled }, set: { state.setBacklightEnabled($0) }))
            } footer: {
                SettingsFooter("Lưu trong bàn phím, áp dụng cho mọi máy.")
            }
            .disabled(!state.isConnected)

            Section {
                LabeledContent("Độ sáng") {
                    Picker("Độ sáng", selection: Binding(
                        get: { state.backlightLevel }, set: { state.setBacklightLevel($0) })) {
                        ForEach(0..<state.backlightLevelCount, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 260)
                }
                .disabled(!state.backlightEnabled)

                LabeledContent("Thời gian sáng sau khi rút tay") {
                    HStack {
                        Slider(value: stepIndex, in: 0...Double(AppState.litSecondsSteps.count - 1), step: 1,
                               onEditingChanged: commitSlider)
                            .frame(width: 180)
                            .labelsHidden()
                            .accessibilityLabel("Thời gian sáng sau khi rút tay")
                            .accessibilityValue(Self.spoken(seconds: shownSeconds))
                        Text(Self.format(seconds: shownSeconds))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .disabled(!state.backlightEnabled)
            } footer: {
                SettingsFooter("Bàn phím không có cảm biến ánh sáng nên không tự chỉnh độ sáng.")
            }
            .disabled(!state.isConnected)

            Section {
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
        Form {
            DisconnectedNotice()

            Section {
                LabeledContent("Mức pin") {
                    Label(state.batteryPercent.map { "\($0)%" } ?? "Chưa rõ", systemImage: state.batterySymbol)
                }
                LabeledContent("Trạng thái", value: state.isCharging ? "Đang sạc" : "Không sạc")
            }

            Section {
                LabeledContent("Nhắc khi pin dưới") {
                    HStack {
                        Text("\(state.lowBatteryThreshold)%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Stepper("Nhắc khi pin dưới", value: $state.lowBatteryThreshold, in: 5...50, step: 5)
                            .labelsHidden()
                    }
                }
                Toggle("Hiện % trên thanh menu", isOn: $state.showBatteryPercentInMenuBar)
            } footer: {
                if state.notificationsDenied {
                    HStack {
                        Label("Thông báo của MXKey Mini đang bị tắt nên sẽ không có nhắc pin yếu.",
                              systemImage: "bell.slash")
                            .font(.callout)
                            .foregroundStyle(.secondary)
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

    private var launchAtLoginValue: String {
        if state.launchAtLogin { return "Luôn bật" }
        return state.launchAtLoginNeedsApproval ? "Cần cho phép" : "Chưa bật"
    }

    var body: some View {
        @Bindable var state = state
        Form {
            Section {
                LabeledContent("Mở khi đăng nhập", value: launchAtLoginValue)
                if let message = state.launchAtLoginMessage {
                    HStack {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Mở Mục đăng nhập") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }

            Section {
                Toggle("Hiện thông báo Caps Lock", isOn: $state.capsLockHUDEnabled)
            }

            Section {
                Toggle("Hiện biểu tượng trên thanh menu", isOn: $state.showMenuBarIcon)
            } footer: {
                SettingsFooter("Khi ẩn, mở lại MXKey Mini (Spotlight, Launchpad hoặc Finder) để mở cài đặt.")
            }

            Section {
                Toggle("Hiện cửa sổ cài đặt khi mở app", isOn: $state.showSettingsOnLaunch)
            } footer: {
                SettingsFooter("Bật: mỗi lần app khởi động (kể cả lúc đăng nhập) cửa sổ cài đặt tự hiện. Tắt: app chạy ngầm.")
            }

            Section {
                PermissionRow(title: "Trợ năng", detail: "Gửi phím tắt và điều khiển hệ thống",
                              granted: state.hasAccessibility, pane: "Privacy_Accessibility")
                PermissionRow(title: "Giám sát đầu vào", detail: "Nhận phím từ bàn phím và Caps Lock",
                              granted: state.hasInputMonitoring, pane: "Privacy_ListenEvent")
            } header: {
                Text("Quyền truy cập")
            }

            Section {
                LabeledContent("MXKey Mini", value: "Phiên bản \(Self.version)")
            } header: {
                Text("Giới thiệu")
            } footer: {
                SettingsFooter("Thay thế Logi Options+ cho bàn phím MX Keys Mini.")
            }
        }
        .onAppear { state.refreshPermissions(); state.refreshLaunchAtLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshPermissions()
            state.refreshLaunchAtLogin()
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
                        .foregroundStyle(.green)
                } else {
                    Label("Chưa cấp", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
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
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
