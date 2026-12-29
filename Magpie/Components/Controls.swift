//
//  Controls.swift
//  Magpie
//
//  Every control but the buttons: switch, choices, stepper, slider, pop-up,
//  fields, keys. Pages, panels, dialogs and settings all take them from here.
//  (Design: Cape → "Components")
//

import SwiftUI

// MARK: - Colors and measurements

enum ControlColor {
    static func rgb(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    static let group = MagpieTheme.adaptive(light: rgb(0xF5F5F6), dark: rgb(0x2C2C30))
    /// The same on frosted glass, which shows through.
    static let glassGroup = MagpieTheme.adaptive(light: .white.opacity(0.55), dark: .white.opacity(0.07))
    static let ink = MagpieTheme.floatingInk
    static let muted = MagpieTheme.adaptive(light: rgb(0x66666B), dark: rgb(0xA3A3A9))
    /// Selected rows, pop-ups, tracks.
    static let fill = MagpieTheme.adaptive(light: .black.opacity(0.06), dark: .white.opacity(0.10))
    static let line = MagpieTheme.adaptive(light: .black.opacity(0.10), dark: .white.opacity(0.12))
    /// Buttons and fields on a group.
    static let raised = MagpieTheme.adaptive(light: .white, dark: rgb(0x414146))
    /// The chosen one of `Segments`.
    static let choice = MagpieTheme.adaptive(light: .black.opacity(0.11), dark: .white.opacity(0.18))
    static let blue = rgb(0x0A7AFF)
    static let green = rgb(0x30B158)
    static let red = rgb(0xC8281C)
    static let warning = MagpieTheme.adaptive(light: rgb(0xB45309), dark: rgb(0xFFB366))
}

enum ControlMetrics {
    /// `PillButton`; small buttons, pop-ups and choices; text fields.
    static let button: CGFloat = 32
    static let control: CGFloat = 28
    static let field: CGFloat = 30
    static let radius: CGFloat = 8
    /// From a choice's word to the edge of its capsule.
    static let choiceInset: CGFloat = 11
}

// MARK: - Switch

/// The app's one switch: flat, blue when on. For a labelled `Toggle` use
/// `.toggleStyle(.magpie)`.
struct MagpieSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    private static let size = CGSize(width: 36, height: 21)

    var body: some View {
        Button {
            withAnimation(MagpieTheme.uiMotion) { isOn.toggle() }
        } label: {
            Capsule()
                .fill(isOn ? ControlColor.blue : Color(white: 0.5).opacity(0.3))
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.27), radius: 1, y: 1)
                        .padding(2)
                }
                .frame(width: Self.size.width, height: Self.size.height)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

struct MagpieToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
            Spacer(minLength: 8)
            MagpieSwitch(isOn: configuration.$isOn)
        }
    }
}

extension ToggleStyle where Self == MagpieToggleStyle {
    static var magpie: MagpieToggleStyle { MagpieToggleStyle() }
}

// MARK: - Choices

/// Choices side by side, the chosen one on a soft capsule.
struct Segments<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(MagpieTheme.uiMotion) { selection = option.value }
                } label: {
                    // As wide as when chosen, so picking one doesn't move the others.
                    Text(option.title)
                        .fontWeight(.medium)
                        .hidden()
                        .overlay {
                            Text(option.title)
                                .fontWeight(isSelected ? .medium : .regular)
                                .foregroundStyle(isSelected ? MagpieTheme.floatingInk : MagpieTheme.floatingMuted)
                        }
                        .font(.system(size: 12))
                        .fixedSize()
                        .padding(.horizontal, ControlMetrics.choiceInset)
                        .frame(height: 26)
                        .background { if isSelected { Capsule().fill(ControlColor.choice) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .frame(height: ControlMetrics.control)
        .fixedSize()
    }
}

/// − value +
struct ValueStepper: View {
    let value: String
    let name: String
    let onStep: (_ up: Bool) -> Void

    var body: some View {
        HStack(spacing: 0) {
            button("minus", "Decrease \(name)") { onStep(false) }
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(ControlColor.ink)
                .frame(width: 54)
            button("plus", "Increase \(name)") { onStep(true) }
        }
        .frame(height: ControlMetrics.control)
        .background(RoundedRectangle(cornerRadius: ControlMetrics.radius, style: .continuous).fill(ControlColor.fill))
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(ControlColor.ink)
                .frame(width: 42, height: ControlMetrics.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Whole steps on a line, the value beside it.
struct StepSlider: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var width: CGFloat = 170
    var showsValue = true

    private static let knob: CGFloat = 20

    var body: some View {
        let shown = min(max(value, range.lowerBound), range.upperBound)
        let x = width * (shown - range.lowerBound) / (range.upperBound - range.lowerBound)
        HStack(spacing: 18) {
            ZStack(alignment: .leading) {
                Capsule().fill(ControlColor.fill).frame(height: 4)
                Capsule().fill(ControlColor.ink).frame(width: x, height: 4)
                Circle()
                    .fill(.white)
                    .strokeBorder(Color.black.opacity(0.13), lineWidth: 0.5)
                    .shadow(color: .black.opacity(0.27), radius: 2, y: 1)
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: x - Self.knob / 2)
            }
            .frame(width: width, height: 28)
            .contentShape(Rectangle().inset(by: -Self.knob / 2))
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let part = min(max(drag.location.x / width, 0), 1)
                set((range.lowerBound + part * (range.upperBound - range.lowerBound)).rounded())
            })
            if showsValue {
                Text("\(Int(shown))")
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ControlColor.ink)
                    .frame(width: 24, alignment: .trailing)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue("\(Int(shown))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(min(range.upperBound, shown + 1))
            case .decrement: set(max(range.lowerBound, shown - 1))
            @unknown default: break
            }
        }
    }

    private func set(_ new: Double) {
        if new != value { value = new }
    }
}

/// The closed state of a pop-up menu.
struct PopUpMenu<Items: View>: View {
    let title: String
    /// nil fills the row.
    var width: CGFloat?
    @ViewBuilder var items: Items

    var body: some View {
        Menu { items } label: {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(ControlColor.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(ControlColor.muted)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(width: width, height: ControlMetrics.control)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: ControlMetrics.radius, style: .continuous).fill(ControlColor.fill))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

// MARK: - Fields

extension View {
    /// The surface of a text field: raised, with a blue ring while typing.
    func fieldSurface(focused: Bool = false, radius: CGFloat = ControlMetrics.radius) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if focused { shape.inset(by: -3).fill(ControlColor.blue.opacity(0.35)) }
            shape.fill(ControlColor.raised)
            shape.strokeBorder(focused ? ControlColor.blue : ControlColor.line, lineWidth: focused ? 1 : 0.5)
        }
    }

    /// The same around a single line.
    func fieldBox(focused: Bool = false) -> some View {
        frame(height: ControlMetrics.field).fieldSurface(focused: focused)
    }
}

/// A field that narrows down the list below it.
struct FilterField: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 7) {
            MenuGlyph(icon: .search, size: 12).foregroundStyle(ControlColor.muted)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(ControlColor.muted))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(ControlColor.ink)
                .focused(isFocused)
                .accessibilityLabel(prompt)
        }
        .padding(.horizontal, 10)
        .fieldBox(focused: isFocused.wrappedValue)
    }
}

// MARK: - Small parts

/// A key of the keyboard, or what is done with the pointer ("Drag").
struct KeyCap: View {
    let text: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ControlColor.ink)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(minWidth: 24, minHeight: 23)
            .background {
                shape.fill(ControlColor.line).offset(y: 1)
                shape.fill(ControlColor.raised)
                shape.strokeBorder(ControlColor.line, lineWidth: 0.5)
            }
    }
}

/// A page in the list at the left of a window.
struct ListRow: View {
    let title: String
    /// SF Symbol, white on a small tile of this color.
    let icon: String
    let tint: UInt32
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ControlColor.rgb(tint)))
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(ControlColor.ink)
                    .lineLimit(1)
            }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(ControlColor.fill)
                        .opacity(isSelected ? 1 : isHovered ? 0.5 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Colors as one painted bar; a click copies the hex.
struct ColorStrip: View {
    struct Swatch {
        let hex: String
        /// Written on tall strips, with the hex below it.
        var name: String?
    }

    let swatches: [Swatch]
    var height: CGFloat = 24
    var radius: CGFloat = 7

    @State private var copied: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        HStack(spacing: 0) {
            ForEach(Array(swatches.enumerated()), id: \.offset) { _, swatch in
                Button {
                    NSPasteboard.general.setText(swatch.hex)
                    copied = swatch.hex
                } label: {
                    Rectangle()
                        .fill(Color(hex: swatch.hex))
                        .overlay { if copied == swatch.hex, swatch.name == nil { check(on: swatch.hex) } }
                        .overlay(alignment: .bottomLeading) { if let name = swatch.name { caption(name, of: swatch) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.microAnimated)
                .focusable(false)
                .help("Copy \(swatch.hex)")
                .accessibilityLabel("Copy \(swatch.hex)")
            }
        }
        .frame(height: height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(MagpieTheme.fg(0.12), lineWidth: 0.5).allowsHitTesting(false) }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { copied = nil }
        }
    }

    private func check(on hex: String) -> some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Self.ink(on: hex))
    }

    private func caption(_ name: String, of swatch: Swatch) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 12, weight: .medium))
            Text(copied == swatch.hex ? "Copied" : swatch.hex).font(.system(size: 11, design: .monospaced))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(Self.ink(on: swatch.hex))
        .padding(.horizontal, 10)
        .padding(.bottom, 9)
    }

    /// Black or white, whichever reads better on the color.
    static func ink(on hex: String) -> Color {
        guard let rgb = ColorIndex.parseHex(hex) else { return .white }
        return 0.299 * rgb.r + 0.587 * rgb.g + 0.114 * rgb.b > 0.6 ? .black.opacity(0.75) : .white
    }
}

// MARK: - Logos

/// A brand logo from the asset catalog (`Logos/`). Single-colour marks are
/// template images, so they follow the theme's ink.
struct BrandLogo: View {
    let name: String
    var size: CGFloat = 20

    var body: some View {
        Image("Logos/\(name)")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .foregroundStyle(ControlColor.ink)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
