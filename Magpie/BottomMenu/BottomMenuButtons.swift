//
//  BottomMenuButtons.swift
//  Magpie
//
//  The two buttons every state of the bottom menu is made of, and the tooltip
//  that teaches their keys.
//

import SwiftUI

/// A 44 pt icon. `isOn` = the place you are in, or an action that is ready.
struct BottomMenuButton: View {
    let icon: MenuIcon
    let title: String
    var key: String?
    var isOn = false
    /// The open section, as in the system's tab bars.
    var isFilled = false
    var rotation: Angle = .zero
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BottomMenuIconLabel(icon: icon, title: title, key: key, isOn: isOn, isFilled: isFilled, rotation: rotation)
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .menuPiece()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Its look, also for controls that bring their own button (`ShareLink`).
struct BottomMenuIconLabel: View {
    let icon: MenuIcon
    let title: String
    var key: String?
    var isOn = false
    /// The open section, as in the system's tab bars.
    var isFilled = false
    var rotation: Angle = .zero

    @State private var isHovered = false

    var body: some View {
        MenuGlyph(icon: icon, isFilled: isFilled)
            .rotationEffect(rotation)
            .foregroundStyle(isOn || isHovered ? MagpieTheme.floatingInk : MagpieTheme.floatingIdle)
            .frame(width: FloatingMetrics.height, height: FloatingMetrics.height)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .menuTooltip(title, key: key, isHovered: isHovered)
            .accessibilityLabel(title)
    }
}

/// A word instead of an icon ("Restore").
struct BottomMenuTextButton: View {
    let title: String
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isDestructive ? MagpieTheme.destructive : MagpieTheme.floatingInk)
                .padding(.horizontal, 13)
                .frame(height: FloatingMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .menuPiece()
    }
}

// MARK: - Tooltip

private extension View {
    func menuTooltip(_ title: String, key: String?, isHovered: Bool) -> some View {
        modifier(MenuTooltip(title: title, key: key, isHovered: isHovered))
    }
}

/// Name and key above the button, after a short rest of the pointer.
private struct MenuTooltip: ViewModifier {
    let title: String
    let key: String?
    let isHovered: Bool

    @Environment(\.hidesMenuTooltips) private var isHidden
    @State private var isShown = false
    /// Something took its place: it stays away until the pointer comes back.
    @State private var isDismissed = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if isShown, !isHidden, !isDismissed {
                    HStack(spacing: 8) {
                        Text(title)
                        if let key { Text(key).opacity(0.65) }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MagpieTheme.onInverted)
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .invertedSurface(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .offset(y: -38)
                    .allowsHitTesting(false)
                    .transition(.opacity.animation(.easeOut(duration: 0.1)))
                }
            }
            .onChange(of: isHidden) { _, hidden in if hidden { isDismissed = true } }
            .onChange(of: isHovered) { _, hovered in if hovered { isDismissed = isHidden } }
            .task(id: isHovered) {
                if isHovered { try? await Task.sleep(for: .milliseconds(350)) }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.12)) { isShown = isHovered }
            }
    }
}

extension EnvironmentValues {
    /// A notice or a panel stands where the tooltips would.
    @Entry var hidesMenuTooltips = false
}
