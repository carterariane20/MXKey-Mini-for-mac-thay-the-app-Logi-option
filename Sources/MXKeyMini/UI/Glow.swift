import AppKit
import SwiftUI

/// Design tokens for the dark "glow" look: near-black surfaces, thin light borders,
/// a soft blue glow + underline on hover, coral for on/selected.
enum Glow {
    // MARK: Surfaces
    static let window = Color(red: 0.047, green: 0.050, blue: 0.058)
    static let nsWindow = NSColor(red: 0.047, green: 0.050, blue: 0.058, alpha: 1)
    static let surface = Color(red: 0.078, green: 0.082, blue: 0.094)
    static let bar = Color(red: 0.063, green: 0.066, blue: 0.075)
    static let control = Color(red: 0.105, green: 0.110, blue: 0.125)
    static let border = Color.white.opacity(0.11)
    static let barBorder = Color.white.opacity(0.24)

    // MARK: Text
    static let text = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.55)
    static let textTertiary = Color.white.opacity(0.32)

    // MARK: Accents
    static let blue = Color(red: 0.30, green: 0.55, blue: 1.0)
    static let coral = Color(red: 0.98, green: 0.25, blue: 0.27)
    static let warning = Color(red: 1.0, green: 0.45, blue: 0.42)
    static let positive = Color(red: 0.35, green: 0.82, blue: 0.52)
    static let switchOff = Color.white.opacity(0.62)

    // MARK: Glow
    static let glowCore = 0.9
    static let glowBlur: CGFloat = 6
    static let underlineWidth: CGFloat = 26
    static let underlineHeight: CGFloat = 2

    // MARK: Shape and spacing
    static let radiusCard: CGFloat = 12
    static let radiusControl: CGFloat = 8
    static let barHeight: CGFloat = 40
    static let rowMinHeight: CGFloat = 40
    static let gutter: CGFloat = 20
    static let sectionSpacing: CGFloat = 18
    static let disabledOpacity = 0.38
    static let hoverAnimation = Animation.easeOut(duration: 0.15)
    /// Hover blue to selected coral, and tab changes.
    static let selectAnimation = Animation.easeInOut(duration: 0.28)
    /// The tab bar's selection glow sliding to a new tab.
    static let slideAnimation = Animation.spring(duration: 0.35, bounce: 0.15)
}

// MARK: - Glow state

enum GlowState: Equatable {
    case idle, hover, on

    /// Disabled controls never glow; on wins over hover.
    init(isOn: Bool, hovered: Bool, enabled: Bool) {
        if !enabled { self = .idle } else if isOn { self = .on } else { self = hovered ? .hover : .idle }
    }

    var color: Color? {
        switch self {
        case .idle: nil
        case .hover: Glow.blue
        case .on: Glow.coral
        }
    }
}

private struct GlowForcedHoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Snapshots only: draw controls as if the pointer were over them.
    var glowForcedHover: Bool {
        get { self[GlowForcedHoverKey.self] }
        set { self[GlowForcedHoverKey.self] = newValue }
    }
}

/// Soft radial glow filling the view, with a short glowing underline on the bottom edge.
/// The blue (hover) and coral (on) glows are separate layers that cross-fade, so hover → on
/// changes colour smoothly instead of switching at once.
struct GlowBackdrop: View {
    let state: GlowState

    var body: some View {
        ZStack {
            GlowLayer(color: Glow.blue).opacity(state == .hover ? 1 : 0)
            GlowLayer(color: Glow.coral).opacity(state == .on ? 1 : 0)
        }
        .allowsHitTesting(false)
    }
}

/// One glow (radial light + underline) in `color`.
struct GlowLayer: View {
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .bottom) {
                Ellipse()
                    .fill(RadialGradient(
                        stops: [.init(color: color.mix(with: .white, by: 0.35).opacity(Glow.glowCore), location: 0),
                                .init(color: color.opacity(0.45), location: 0.45),
                                .init(color: color.opacity(0), location: 1)],
                        center: .init(x: 0.5, y: 0.6), startRadius: 0,
                        endRadius: max(size.width, size.height) * 0.55))
                    .frame(width: min(size.width * 1.05, 84), height: size.height * 1.2)
                    .blur(radius: Glow.glowBlur)
                Capsule()
                    .fill(color.mix(with: .white, by: 0.35))
                    .frame(width: min(Glow.underlineWidth, size.width * 0.6), height: Glow.underlineHeight)
                    .shadow(color: color, radius: 3)
                    .shadow(color: color.opacity(0.8), radius: 7)
            }
            .frame(width: size.width, height: size.height, alignment: .bottom)
        }
    }
}

/// A fixed-size cell that glows blue on hover and coral when on.
/// `chrome` draws its own dark rounded well (corner radius); nil when a `GlowBar` supplies the surface.
struct GlowCell<Content: View>: View {
    var isOn = false
    var width: CGFloat?
    var height: CGFloat
    var chrome: CGFloat?
    var onHover: ((Bool) -> Void)?
    /// false: no blue hover glow (e.g. a tab whose selection glow is drawn by its bar).
    var hoverGlow = true
    @ViewBuilder var content: Content

    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.glowForcedHover) private var forcedHover

    private var state: GlowState { GlowState(isOn: isOn, hovered: hoverGlow && (hovered || forcedHover), enabled: isEnabled) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: chrome ?? 0, style: .continuous)
        content
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background {
                if chrome != nil { shape.fill(Glow.control) }
                GlowBackdrop(state: state)
            }
            // In a bar the glow may spill past the cell; the bar clips it.
            .mask { shape.padding(chrome == nil ? -24 : 0) }
            .overlay {
                if chrome != nil { shape.strokeBorder(borderColor, lineWidth: 1) }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : Glow.disabledOpacity)
            .animation(state == .on ? Glow.selectAnimation : Glow.hoverAnimation, value: state)
            .onHover { inside in
                hovered = inside
                onHover?(inside)
            }
    }

    private var borderColor: Color {
        switch state {
        case .idle: Glow.border
        case .hover: Glow.blue.opacity(0.45)
        case .on: Glow.coral.opacity(0.5)
        }
    }
}

// MARK: - Switch

/// The switch glyph: grey outline when off, filled coral pill with a white knob when on.
struct GlowSwitch: View {
    let isOn: Bool

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Glow.coral : Color.clear)
            Capsule().strokeBorder(isOn ? Color.clear : Glow.switchOff, lineWidth: 1.6)
            Circle()
                .fill(isOn ? Color.white : Glow.switchOff)
                .frame(width: 11, height: 11)
                .padding(.horizontal, 4.5)
        }
        .frame(width: 34, height: 20)
        .shadow(color: isOn ? Glow.coral.opacity(0.7) : .clear, radius: 6)
        .animation(.snappy(duration: 0.18), value: isOn)
    }
}

/// Label on the leading side, the switch in a small glowing capsule well on the trailing side.
struct GlowToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlowToggleRow(configuration: configuration)
    }
}

private struct GlowToggleRow: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack {
            configuration.label
                .foregroundStyle(Glow.text)
                .opacity(isEnabled ? 1 : Glow.disabledOpacity)
            Spacer(minLength: 12)
            Button { configuration.$isOn.wrappedValue.toggle() } label: {
                GlowCell(isOn: configuration.isOn, width: 58, height: 32, chrome: 16) {
                    GlowSwitch(isOn: configuration.isOn)
                }
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

// MARK: - Buttons

/// Dark rounded button; blue glow on hover, coral when `isOn`, coral text for destructive buttons.
struct GlowButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        GlowButtonBody(configuration: configuration, isOn: isOn)
    }
}

private struct GlowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.glowForcedHover) private var forcedHover

    private var state: GlowState { GlowState(isOn: isOn, hovered: hovered || forcedHover, enabled: isEnabled) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Glow.radiusControl, style: .continuous)
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(configuration.role == .destructive ? Glow.coral : Glow.text)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background {
                shape.fill(Glow.control)
                GlowBackdrop(state: state)
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(state == .hover ? Glow.blue.opacity(0.45)
                                   : state == .on ? Glow.coral.opacity(0.5) : Glow.border, lineWidth: 1)
            }
            .contentShape(shape)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .opacity(isEnabled ? 1 : Glow.disabledOpacity)
            .animation(Glow.hoverAnimation, value: state)
            .onHover { hovered = $0 }
    }
}

/// An SF Symbol in a glowing cell; for toolbars and steppers.
struct GlowIconButton: View {
    let symbol: String
    var width: CGFloat = 44
    var height: CGFloat = Glow.barHeight
    var onHover: ((Bool) -> Void)?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlowCell(width: width, height: height, onHover: onHover) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Glow.text)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Containers

/// The dark pill toolbar with a thin light border; cells glow inside it.
struct GlowBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(.horizontal, 8)
            .frame(height: Glow.barHeight)
            .background(Capsule().fill(Glow.bar))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Glow.barBorder, lineWidth: 1))
    }
}

/// Small dark tooltip pill.
struct GlowTooltip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Glow.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Glow.control))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Glow.border, lineWidth: 1))
            .fixedSize()
    }
}

/// Rounded dark card with a thin light border.
struct GlowCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(RoundedRectangle(cornerRadius: Glow.radiusCard, style: .continuous).fill(Glow.surface))
            .overlay(RoundedRectangle(cornerRadius: Glow.radiusCard, style: .continuous)
                .strokeBorder(Glow.border, lineWidth: 1))
    }
}

/// A page of `GlowSection`s.
struct GlowForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Glow.sectionSpacing) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Settings section: optional header, rows in a card separated by hairlines, optional footer.
struct GlowSection<Content: View, Footer: View>: View {
    var header: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let header {
                Text(header)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Glow.textSecondary)
                    .padding(.leading, 4)
            }
            GlowCard {
                VStack(spacing: 0) {
                    Group(subviews: content) { rows in
                        ForEach(rows) { row in
                            if row.id != rows.first?.id {
                                Rectangle().fill(Glow.border).frame(height: 1)
                            }
                            row
                                .frame(maxWidth: .infinity, minHeight: Glow.rowMinHeight, alignment: .leading)
                                .padding(.vertical, 4)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            footer.padding(.horizontal, 4)
        }
    }
}

extension GlowSection where Footer == EmptyView {
    init(header: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(header: header, content: content, footer: { EmptyView() })
    }
}

/// Label leading, control trailing.
struct GlowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlowLabeledRow(configuration: configuration)
    }
}

private struct GlowLabeledRow: View {
    let configuration: LabeledContentStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack {
            configuration.label
                .foregroundStyle(Glow.text)
                .opacity(isEnabled ? 1 : Glow.disabledOpacity)
            Spacer(minLength: 12)
            configuration.content.foregroundStyle(Glow.textSecondary)
        }
    }
}

extension View {
    /// The glow look for a whole page: dark, toggles/buttons/rows restyled.
    func glowControls() -> some View {
        self
            .toggleStyle(GlowToggleStyle())
            .buttonStyle(GlowButtonStyle())
            .labeledContentStyle(GlowLabeledContentStyle())
            .font(.system(size: 13))
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}

// MARK: - Selectors

/// Row of numbered segments in a pill; the selected one is a coral pill with a red glow.
struct GlowSegmented: View {
    let label: String
    let count: Int
    let selection: Int
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                let selected = index == selection
                Button { onSelect(index) } label: {
                    GlowCell(isOn: selected, width: 32, height: 32) {
                        Text("\(index)")
                            .font(.system(size: 12, weight: selected ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(selected ? Color.white : Glow.textSecondary)
                            .frame(width: 22, height: 20)
                            .background(Capsule().fill(selected ? Glow.coral : Color.clear))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(index)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .background(Capsule().fill(Glow.bar))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Glow.barBorder, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Dark field showing the selected title; click opens a native menu with a checkmark on the selection.
struct GlowMenuPicker<Value: Hashable>: View {
    /// `value` nil = separator.
    struct Option {
        let title: String
        let value: Value?

        static var separator: Option { Option(title: "", value: nil) }
    }

    let label: String
    let options: [Option]
    let selection: Value
    let onSelect: (Value) -> Void

    private var selectedTitle: String { options.first { $0.value == selection }?.title ?? "" }

    var body: some View {
        Button(action: popUp) {
            HStack(spacing: 8) {
                Text(selectedTitle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Glow.textSecondary)
            }
        }
        .buttonStyle(GlowButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(selectedTitle)
    }

    private func popUp() {
        let menu = NSMenu()
        menu.appearance = NSAppearance(named: .darkAqua)
        var selectedItem: NSMenuItem?
        for option in options {
            guard let value = option.value else {
                menu.addItem(.separator())
                continue
            }
            // Like Picker: choosing the current value again does nothing.
            let item = ClosureMenuItem(title: option.title) { if value != selection { onSelect(value) } }
            if value == selection {
                item.state = .on
                selectedItem = item
            }
            menu.addItem(item)
        }
        menu.popUp(positioning: selectedItem, at: NSEvent.mouseLocation, in: nil)
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}

/// − / + pair in a small pill.
struct GlowStepper: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1

    var body: some View {
        HStack(spacing: 0) {
            GlowIconButton(symbol: "minus", width: 32, height: 26) { value = max(value - step, range.lowerBound) }
                .disabled(value <= range.lowerBound)
            Rectangle().fill(Glow.border).frame(width: 1, height: 14)
            GlowIconButton(symbol: "plus", width: 32, height: 26) { value = min(value + step, range.upperBound) }
                .disabled(value >= range.upperBound)
        }
        .background(Capsule().fill(Glow.control))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Glow.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }
}

/// Coral-filled track with a white knob; blue glow on hover. Steps like `Slider(step:)`.
struct GlowSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var hovered = false
    @State private var dragging = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.glowForcedHover) private var forcedHover

    private let knob: CGFloat = 14

    private var fraction: Double {
        guard range.upperBound > range.lowerBound else { return 0 }
        return (value - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    private var state: GlowState {
        GlowState(isOn: false, hovered: hovered || dragging || forcedHover, enabled: isEnabled)
    }

    var body: some View {
        GeometryReader { geo in
            let usable = geo.size.width - knob
            let x = usable * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(Glow.control)
                    .overlay(Capsule().strokeBorder(Glow.border, lineWidth: 1))
                    .frame(height: 6)
                Capsule().fill(isEnabled ? Glow.coral : Glow.textTertiary)
                    .frame(width: x + knob / 2, height: 6)
                    .shadow(color: isEnabled ? Glow.coral.opacity(0.6) : .clear, radius: 4)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .background {
                        if let color = state.color {
                            Circle().fill(color.opacity(0.4)).frame(width: knob * 2, height: knob * 2)
                                .blur(radius: 5)
                        }
                    }
                    .shadow(color: .black.opacity(0.5), radius: 1.5, y: 0.5)
                    .offset(x: x)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !dragging {
                        dragging = true
                        onEditingChanged(true)
                    }
                    set(fromX: drag.location.x, usable: usable)
                }
                .onEnded { drag in
                    set(fromX: drag.location.x, usable: usable)
                    dragging = false
                    onEditingChanged(false)
                })
        }
        .frame(height: 24)
        .opacity(isEnabled ? 1 : Glow.disabledOpacity)
        .animation(Glow.hoverAnimation, value: state)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityAdjustableAction { direction in
            onEditingChanged(true)
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
            onEditingChanged(false)
        }
    }

    private func set(fromX x: CGFloat, usable: CGFloat) {
        guard usable > 0 else { return }
        let raw = range.lowerBound + Double(min(max((x - knob / 2) / usable, 0), 1)) * (range.upperBound - range.lowerBound)
        let stepped = (raw / step).rounded() * step
        if stepped != value { value = stepped }
    }
}

// MARK: - Window

/// Makes the hosting window near-black with a transparent title bar, always dark.
struct GlowWindowStyler: NSViewRepresentable {
    var onWindow: (@MainActor (NSWindow) -> Void)?

    func makeNSView(context: Context) -> StylerView {
        let view = StylerView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: StylerView, context: Context) {}

    final class StylerView: NSView {
        var onWindow: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.appearance = NSAppearance(named: .darkAqua)
            window.titlebarAppearsTransparent = true
            window.backgroundColor = Glow.nsWindow
            onWindow?(window)
        }
    }
}

// MARK: - Gallery (snapshots only)

/// Every part in every state, for checking the look against the reference.
struct GlowGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            caption("Switch in bar: OFF · HOVER · ON · ON+HOVER · DISABLED")
            HStack(spacing: 14) {
                barSwitch(isOn: false, hover: false)
                barSwitch(isOn: false, hover: true)
                barSwitch(isOn: true, hover: false)
                barSwitch(isOn: true, hover: true)
                barSwitch(isOn: false, hover: true).disabled(true)
            }
            caption("Toolbar: hover on −")
            GlowBar {
                GlowCell(width: 56, height: Glow.barHeight) { GlowSwitch(isOn: false) }
                GlowCell(width: 44, height: Glow.barHeight) { icon("minus") }
                    .environment(\.glowForcedHover, true)
                GlowCell(width: 44, height: Glow.barHeight) { icon("plus") }
                GlowCell(width: 44, height: Glow.barHeight) { icon("moon") }
                GlowCell(width: 44, height: Glow.barHeight) { icon("gearshape") }
            }
            GlowTooltip(text: "Fn Lock: tắt")
            caption("Toggle rows: OFF · HOVER · ON")
            GlowSection {
                Toggle("Tắt", isOn: .constant(false))
                Toggle("Hover", isOn: .constant(false)).environment(\.glowForcedHover, true)
                Toggle("Bật", isOn: .constant(true))
                Toggle("Tắt (không dùng được)", isOn: .constant(false)).disabled(true)
            }
            caption("Buttons: idle · hover · on · destructive · disabled")
            HStack(spacing: 8) {
                Button("Chọn app khác…") {}
                Button("Chọn app khác…") {}.environment(\.glowForcedHover, true)
                Button("Nhấn tổ hợp phím…") {}.buttonStyle(GlowButtonStyle(isOn: true))
                Button("Khôi phục", role: .destructive) {}
                Button("Tắt") {}.disabled(true)
            }
            caption("Segments · slider idle/hover · stepper")
            GlowSegmented(label: "Độ sáng", count: 8, selection: 3) { _ in }
            HStack(spacing: 20) {
                GlowSlider(value: .constant(3), range: 0...8).frame(width: 160)
                GlowSlider(value: .constant(5), range: 0...8).frame(width: 160)
                    .environment(\.glowForcedHover, true)
                GlowStepper(label: "Bước", value: .constant(10), range: 5...50, step: 5)
            }
        }
        .padding(Glow.gutter)
        .frame(width: 640, alignment: .leading)
        .background(Glow.window)
        .glowControls()
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Glow.textTertiary)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 15)).foregroundStyle(Glow.text)
    }

    private func barSwitch(isOn: Bool, hover: Bool) -> some View {
        GlowBar {
            GlowCell(isOn: isOn, width: 56, height: Glow.barHeight) { GlowSwitch(isOn: isOn) }
                .environment(\.glowForcedHover, hover)
        }
    }
}
