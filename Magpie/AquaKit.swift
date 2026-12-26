//
//  AquaKit.swift
//  Magpie
//
//  "Golden Gate × Aqua" control kit (design: Cape → Magpie → "Golden Gate × Aqua").
//  Golden Gate bones (edge-to-edge sidebars, a real toolbar, calm flat surfaces)
//  dressed in Mac OS X Aqua materials — but only on controls:
//    • `AquaGel` (ContentView.swift)       — blue, the 1–2 primary actions per screen
//    • `AquaSecondary` (ContentView.swift) — white/grey lens, every secondary action
//    • `AquaPressed`                        — the neutral "sunk in" selected state
//    • `AquaFieldBezel` / `.aquaField`      — inset white well, blue glow on focus
//    • `AquaSegmented`                      — lens segments, selected one pressed grey
//    • `AquaPopUpLabel`                     — lens capsule + etched double-arrow cap
//    • `AquaStepper`, `AquaBead`, `AquaLED`, `AquaHighlightBar`, `EtchedDivider`,
//      `AquaTrafficLights`
//  Selection is pressed grey, never blue. The blue highlight bar is only for menu
//  rows and the settings source list.
//

import SwiftUI

// MARK: - Pressed (neutral selected state)

/// A control face pushed into the surface: darker grey, shaded from the top.
/// Used for selected segments, toggled tool buttons and an open popover's button.
struct AquaPressed<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        shape
            .fill(
                LinearGradient(
                    stops: dark
                        ? [.init(color: Color(white: 0.13), location: 0),
                           .init(color: Color(white: 0.17), location: 1)]
                        : [.init(color: Color(white: 0.725), location: 0),
                           .init(color: Color(white: 0.81), location: 0.6),
                           .init(color: Color(white: 0.85), location: 1)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .shadow(.inner(color: .black.opacity(dark ? 0.6 : 0.32), radius: 1.5, y: 1.5))
            )
            .overlay(shape.strokeBorder(Color.black.opacity(dark ? 0.5 : 0.3), lineWidth: 0.5))
            .flattened(margin: 0)
    }
}

// MARK: - Text field bezel

/// Aqua inset text well: white (graphite in dark) fill, dark inner shadow under
/// the top edge, grey rim; a blue rim + soft blue glow while focused.
struct AquaFieldBezel<S: InsettableShape>: View {
    let shape: S
    var focused: Bool = false
    var invalid: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let rim: Color = invalid
            ? Color(red: 0.86, green: 0.22, blue: 0.2).opacity(0.8)
            : focused
                ? MagpieTheme.accent.opacity(0.85)
                : (dark ? Color.white.opacity(0.14) : Color.black.opacity(0.3))
        ZStack {
            shape.fill(
                (dark ? Color(white: 0.08) : Color.white)
                    .shadow(.inner(color: .black.opacity(dark ? 0.6 : 0.16), radius: 1.2, y: 1.5))
            )
            shape.strokeBorder(rim, lineWidth: focused || invalid ? 1 : 0.5)
        }
        .background(
            // Focus glow just outside the rim.
            shape.inset(by: -1.75)
                .stroke(MagpieTheme.accent.opacity(focused ? (dark ? 0.5 : 0.38) : 0), lineWidth: 3.5)
        )
        .flattened(margin: 4)
        .animation(MagpieTheme.microMotion, value: focused)
    }
}

extension View {
    /// Rounded-rect Aqua text well behind a field or editor.
    func aquaField(focused: Bool = false, invalid: Bool = false, cornerRadius: CGFloat = 6) -> some View {
        background(AquaFieldBezel(
            shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            focused: focused,
            invalid: invalid
        ))
    }

    /// Capsule Aqua text well (search fields).
    func aquaSearchField(focused: Bool = false) -> some View {
        background(AquaFieldBezel(shape: Capsule(), focused: focused))
    }
}

// MARK: - Etched divider

/// Classic Aqua separator: a dark line with a light line beside it, so it reads
/// as cut into the surface rather than drawn on it.
struct EtchedDivider: View {
    var vertical: Bool = false
    var length: CGFloat? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let shade = Color.black.opacity(dark ? 0.55 : 0.14)
        let light = Color.white.opacity(dark ? 0.07 : 0.9)
        Group {
            if vertical {
                HStack(spacing: 0) {
                    Rectangle().fill(shade).frame(width: 1)
                    Rectangle().fill(light).frame(width: 1)
                }
                .frame(height: length)
            } else {
                VStack(spacing: 0) {
                    Rectangle().fill(shade).frame(height: 1)
                    Rectangle().fill(light).frame(height: 1)
                }
                .frame(width: length)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Segmented control

/// The selected segment's face: dark graphite pushed into the control, the same
/// look as the Library/Collections/Boards dock. White text goes on it.
struct AquaPressedSegment: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Rectangle().fill(
            LinearGradient(
                colors: [Color(white: dark ? 0.06 : 0.34), Color(white: dark ? 0.13 : 0.50)],
                startPoint: .top, endPoint: .bottom)
            .shadow(.inner(color: .black.opacity(dark ? 0.6 : 0.4), radius: 2, y: 1.5))
        )
    }
}

/// Aqua segmented control: one lens capsule split by etched dividers; the
/// selected segment is pressed in (graphite, never blue).
struct AquaSegmented: View {
    let labels: [String]
    let selectedIndex: Int?
    var height: CGFloat = 26
    /// Stretch segments to fill the available width (equal widths).
    var fill: Bool = false
    var fontSize: CGFloat = 12
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { i in
                if i > 0 {
                    EtchedDivider(vertical: true)
                        .opacity(i == selectedIndex || i - 1 == selectedIndex ? 0 : 1)
                }
                Button { onSelect(i) } label: {
                    segmentLabel(i)
                        .padding(.horizontal, 13)
                        .frame(maxWidth: fill ? .infinity : nil)
                        .frame(height: height)
                        .background {
                            // Runs over the hidden dividers on both sides.
                            if i == selectedIndex { AquaPressedSegment().padding(.horizontal, -2) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
        }
        // Pin the height: the dividers stretch to whatever is offered, which made
        // the control taller than the selected segment's fill.
        .frame(height: height)
        .clipShape(Capsule())
        .background(AquaSecondary(shape: Capsule()))
        .overlay(Capsule().strokeBorder(Color.black.opacity(colorScheme == .dark ? 0.55 : 0.28), lineWidth: 0.5))
        .animation(MagpieTheme.microMotion, value: selectedIndex)
    }

    @ViewBuilder private func segmentLabel(_ i: Int) -> some View {
        let text = Text(labels[i])
            .font(.system(size: fontSize, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
        if i == selectedIndex {
            text.foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 0, y: -0.5)
        } else {
            text.aquaSecondaryInk()
        }
    }
}

// MARK: - Pop-up button label

/// The face of an Aqua pop-up button: lens capsule with the title on the left
/// and an etched cap holding the double arrow on the right. Use it as the label
/// of a `Menu` or of a button that opens a custom menu.
struct AquaPopUpLabel: View {
    let title: String
    var icon: String? = nil
    var height: CGFloat = 28
    var minWidth: CGFloat? = nil
    var fontSize: CGFloat = 13
    /// Stretch to the available width (title left, cap right).
    var expand: Bool = false
    var isLoading: Bool = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: fontSize - 2, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: fontSize, weight: .semibold))
                    .lineLimit(1)
                if isLoading {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.leading, 13)
            .padding(.trailing, 10)
            .frame(minWidth: minWidth.map { max(0, $0 - 26) }, maxWidth: expand ? .infinity : nil, alignment: .leading)

            HStack(spacing: 0) {
                EtchedDivider(vertical: true)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .frame(maxWidth: .infinity)
            }
            .frame(width: 24)
        }
        .aquaSecondaryInk()
        .frame(height: height)
        .background(AquaSecondary(shape: Capsule()))
        .contentShape(Capsule())
    }
}

// MARK: - Stepper

/// Classic Aqua stepper: two stacked lens halves with solid triangles.
struct AquaStepper: View {
    var canIncrement: Bool = true
    var canDecrement: Bool = true
    var height: CGFloat = 26
    let onIncrement: () -> Void
    let onDecrement: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            half(up: true, enabled: canIncrement, action: onIncrement)
            EtchedDivider()
            half(up: false, enabled: canDecrement, action: onDecrement)
        }
        .frame(width: 17, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .background(AquaSecondary(shape: RoundedRectangle(cornerRadius: 6, style: .continuous)))
    }

    private func half(up: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: up ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.system(size: 6.5))
                .aquaSecondaryInk()
                .opacity(enabled ? 1 : 0.3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .focusable(false)
    }
}

// MARK: - Bead (color swatch)

/// A glossy color bead: the swatch with a white reflection on its upper half,
/// a light pooling at the bottom and a thin dark rim.
struct AquaBead: View {
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        ZStack(alignment: .top) {
            Circle().fill(color)
            // Light kept small and thin so the swatch reads as its true
            // colour (a 90 % white gloss over half the bead washed it out).
            Circle().fill(
                RadialGradient(
                    colors: [Color.white.opacity(0.16), .clear],
                    center: .bottom,
                    startRadius: 0,
                    endRadius: size * 0.5
                )
            )
            Ellipse()
                .fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.56, height: size * 0.34)
                .padding(.top, size * 0.08)
            Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.25), radius: 0.75, y: 1)
        .flattened(margin: 3)
    }
}

// MARK: - LED

/// Glossy status light (green = ok, amber = working, red = failed, grey = off).
struct AquaLED: View {
    let color: Color
    var size: CGFloat = 9
    var glow: Bool = true

    var body: some View {
        ZStack(alignment: .top) {
            Circle().fill(
                RadialGradient(
                    colors: [color.opacity(0.55), color],
                    center: UnitPoint(x: 0.5, y: 0.85),
                    startRadius: 0,
                    endRadius: size * 0.7
                )
            )
            Ellipse()
                .fill(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.6, height: size * 0.45)
                .padding(.top, size * 0.08)
            Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
        }
        .frame(width: size, height: size)
        .shadow(color: glow ? color.opacity(0.6) : .clear, radius: 2.5)
    }
}

// MARK: - Highlight bar (menus, source list)

/// The classic Aqua selection bar: glossy blue with a hard midline. Only for
/// menu rows and the settings source list — everything else selects in grey.
struct AquaHighlightBar<S: InsettableShape>: View {
    let shape: S
    var destructive: Bool = false

    var body: some View {
        // Bright upper half, hard midline, deep lower half lifting again at
        // the bottom — the unmistakable Aqua selection gloss.
        let stops: [Gradient.Stop] = destructive
            ? [.init(color: Color(red: 1, green: 0.62, blue: 0.58), location: 0),
               .init(color: Color(red: 0.98, green: 0.42, blue: 0.37), location: 0.49),
               .init(color: Color(red: 0.80, green: 0.12, blue: 0.09), location: 0.5),
               .init(color: Color(red: 0.93, green: 0.28, blue: 0.22), location: 1)]
            : [.init(color: Color(red: 150/255, green: 196/255, blue: 1), location: 0),
               .init(color: Color(red: 88/255, green: 152/255, blue: 248/255), location: 0.49),
               .init(color: Color(red: 22/255, green: 92/255, blue: 218/255), location: 0.5),
               .init(color: Color(red: 64/255, green: 140/255, blue: 246/255), location: 1)]
        shape
            .fill(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom))
            .overlay(
                // Thin white sheen just inside the top edge.
                shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.55), .clear, .clear], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            )
            .overlay(shape.strokeBorder(
                destructive ? Color(red: 0.5, green: 0.05, blue: 0.03).opacity(0.5) : Color(red: 12/255, green: 60/255, blue: 160/255).opacity(0.55),
                lineWidth: 0.5
            ))
    }
}

extension View {
    /// White embossed text on the blue highlight bar.
    func aquaHighlightInk() -> some View {
        foregroundStyle(Color.white)
            .shadow(color: MagpieTheme.aquaNavy.opacity(0.4), radius: 0, y: -0.5)
    }
}

// MARK: - Traffic lights

/// Native window controls for an in-window panel (the settings window): the
/// system's own buttons from `NSWindow.standardWindowButton(_:for:)`, so they
/// look exactly like the real ones. Only close is live; the panel can't be
/// minimised or zoomed, so those two are disabled, as macOS shows them.
struct AquaTrafficLights: NSViewRepresentable {
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onClose: onClose) }

    func makeNSView(context: Context) -> NSStackView {
        let mask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let buttons: [NSButton] = [.closeButton, .miniaturizeButton, .zoomButton].compactMap {
            NSWindow.standardWindowButton($0, for: mask)
        }
        if let close = buttons.first {
            close.target = context.coordinator
            close.action = #selector(Coordinator.close)
            close.toolTip = "Close"
        }
        buttons.dropFirst().forEach { $0.isEnabled = false }
        let stack = NSStackView(views: buttons)
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.setHuggingPriority(.required, for: .horizontal)
        return stack
    }

    func updateNSView(_ nsView: NSStackView, context: Context) {
        context.coordinator.onClose = onClose
    }

    final class Coordinator: NSObject {
        var onClose: () -> Void
        init(onClose: @escaping () -> Void) { self.onClose = onClose }
        @objc func close() { onClose() }
    }
}

// MARK: - Group box

/// Golden Gate group box: a calm card with a crisp 10 pt corner and a fine
/// rim — the container for settings rows and detail cards.
struct AquaGroupBox: View {
    var cornerRadius: CGFloat = 10
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(dark ? Color.white.opacity(0.045) : Color.white)
            .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.09) : Color.black.opacity(0.13), lineWidth: 0.5))
    }
}
