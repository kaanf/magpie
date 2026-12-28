//
//  Buttons.swift
//  Magpie
//
//  Every button of pages, panels, dialogs and settings. Two sizes: `PillButton`
//  for the main actions of a page or dialog, `SmallPill` inside panels and rows.
//  (Design: Cape → "Components")
//

import SwiftUI
import AppKit

enum PillRole {
    /// Black; white in the dark theme.
    case primary
    /// Grey, on a plain card or page.
    case quiet
    /// White with a hairline, on a group or a picture.
    case raised
    case destructive
}

private struct PillFace: ViewModifier {
    let role: PillRole
    var isOn = false

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(ink)
            .background { surface }
            .opacity(isEnabled ? isHovered ? 0.85 : 1 : 0.45)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }

    private var ink: Color {
        switch role {
        case .primary: return MagpieTheme.onInverted
        case .quiet, .raised: return MagpieTheme.floatingInk
        case .destructive: return .white
        }
    }

    @ViewBuilder private var surface: some View {
        switch role {
        case .primary: Capsule().fill(MagpieTheme.inverted)
        case .quiet: Capsule().fill(ControlColor.fill)
        case .raised:
            Capsule().fill(isOn ? MagpieTheme.fg(0.10) : MagpieTheme.raised)
            Capsule().strokeBorder(MagpieTheme.fg(0.12), lineWidth: 0.5)
        case .destructive: Capsule().fill(ControlColor.red)
        }
    }
}

/// The normal button, 32 pt high.
struct PillButton: View {
    let title: String
    var icon: MenuIcon?
    /// Overlapping dots before the title.
    var colors: [String] = []
    var role = PillRole.primary
    /// Shown after the title.
    var key: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { MenuGlyph(icon: icon, size: 12) }
                if !colors.isEmpty {
                    HStack(spacing: -5) {
                        ForEach(colors, id: \.self) { hex in
                            Circle().fill(Color(hex: hex))
                                .overlay { Circle().strokeBorder(MagpieTheme.raised, lineWidth: 1) }
                                .frame(width: 14, height: 14)
                        }
                    }
                }
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                if let key { Text(key).font(.system(size: 12)).opacity(0.65) }
            }
            .padding(.horizontal, 16)
            .frame(height: ControlMetrics.button)
            .modifier(PillFace(role: role))
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
    }
}

/// The black button with a second one at its end that opens a menu.
struct SplitPillButton<Icon: View>: View {
    let title: String
    let menuTitle: String
    @ViewBuilder let icon: Icon
    let action: () -> Void
    let onMenu: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 7) {
                    icon
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
                }
                .padding(.leading, 13)
                .padding(.trailing, 11)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            Rectangle().fill(MagpieTheme.onInverted.opacity(0.25)).frame(width: 1, height: 16)
            Button(action: onMenu) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.leading, 9)
                    .padding(.trailing, 12)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .help(menuTitle)
            .accessibilityLabel(menuTitle)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .frame(height: ControlMetrics.button)
        .modifier(PillFace(role: .primary))
        .fixedSize()
    }
}

/// The small button, 28 pt high: inside panels, fields and rows.
struct SmallPill: View {
    let title: String
    var icon: MenuIcon?
    var role = PillRole.raised
    /// Pressed in while what it opened is there.
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { MenuGlyph(icon: icon, size: 12) }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, icon == nil ? 14 : 10)
            .padding(.trailing, icon == nil ? 14 : 12)
            .frame(height: ControlMetrics.control)
            .modifier(PillFace(role: role, isOn: isOn))
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
    }
}

/// A word that does something, without a surface: grey, darker under the pointer.
struct TextButton: View {
    let title: String
    var size: CGFloat = 13
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isHovered ? MagpieTheme.floatingInk : MagpieTheme.floatingMuted)
                .lineLimit(1)
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .fixedSize()
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { isHovered = $0 }
    }
}

/// An icon inside a panel, 28 pt; its square shows under the pointer.
struct IconButton: View {
    let icon: MenuIcon
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            MenuGlyph(icon: icon, size: 12)
                .foregroundStyle(isHovered ? MagpieTheme.floatingInk : MagpieTheme.floatingMuted)
                .frame(width: ControlMetrics.control, height: ControlMetrics.control)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(MagpieTheme.floatingHighlight)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The round ✕ of windows and panels.
struct CloseButton: View {
    var title = "Close"
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: MenuIcon.close.rawValue)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? ControlColor.ink : ControlColor.muted)
                .frame(width: ControlMetrics.control, height: ControlMetrics.control)
                .background(Circle().fill(ControlColor.fill))
                .contentShape(Circle())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help("Close (Esc)")
        .accessibilityLabel(title)
    }
}

/// Says "Copied" for a moment after a click.
struct CopyButton<Label: View>: View {
    let text: String
    /// The button for "copied or not" and the action to run.
    @ViewBuilder let label: (_ isCopied: Bool, _ copy: @escaping () -> Void) -> Label

    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        label(isCopied) {
            NSPasteboard.general.setText(text)
            copies += 1
        }
        .task(id: copies) {
            guard copies > 0 else { return }
            isCopied = true
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { isCopied = false }
        }
    }
}

extension CopyButton where Label == SmallPill {
    init(title: String, text: String, role: PillRole = .raised) {
        self.init(text: text) { isCopied, copy in SmallPill(title: isCopied ? "Copied" : title, role: role, action: copy) }
    }
}

extension CopyButton where Label == PillButton {
    /// The normal size, for the bottom of dialogs.
    init(largeTitle title: String, text: String) {
        self.init(text: text) { isCopied, copy in PillButton(title: isCopied ? "Copied" : title, role: .quiet, action: copy) }
    }
}
