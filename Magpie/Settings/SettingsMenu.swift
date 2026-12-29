//
//  SettingsMenu.swift
//  Magpie
//
//  The bottom menu while the settings are open: the way back and their pages,
//  as wide as the panel that stands on it. (C1, C4)
//

import SwiftUI

struct SettingsMenu: View {
    let settings: SettingsState
    let onBack: () -> Void

    var body: some View {
        // A small or zoomed window has no room for the words.
        ViewThatFits(in: .horizontal) {
            row(hasTitles: true)
            row(hasTitles: false)
        }
        .frame(maxWidth: SettingsMetrics.width)
        .frame(height: FloatingMetrics.height)
    }

    private func row(hasTitles: Bool) -> some View {
        HStack(spacing: 0) {
            BottomMenuButton(icon: .back, title: "Close settings", isOn: true, action: onBack)
                .padding(.leading, -6)
            ForEach(SettingsTab.allCases) { tab in
                Spacer(minLength: 0)
                SettingsMenuItem(tab: tab, isSelected: tab == settings.tab, hasTitle: hasTitles) {
                    withAnimation(MagpieTheme.uiMotion) { settings.tab = tab }
                }
            }
        }
        .padding(.horizontal, 6)
    }
}

/// A word; the open page has its icon too, on a soft capsule.
private struct SettingsMenuItem: View {
    let tab: SettingsTab
    let isSelected: Bool
    let hasTitle: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isSelected || !hasTitle {
                    MenuGlyph(icon: tab.icon, size: 14)
                        .transition(.opacity)
                }
                if hasTitle {
                    Text(tab.title)
                        .font(.system(size: FloatingMetrics.menuText, weight: isSelected ? .medium : .regular))
                        .fixedSize()
                }
            }
            .foregroundStyle(isSelected || isHovered ? MagpieTheme.floatingInk : MagpieTheme.floatingMuted)
            .padding(.horizontal, 13)
            .frame(height: 32)
            .background { if isSelected { Capsule().fill(ControlColor.fill).transition(.opacity) } }
            .frame(height: FloatingMetrics.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
