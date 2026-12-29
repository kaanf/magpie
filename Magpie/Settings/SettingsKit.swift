//
//  SettingsKit.swift
//  Magpie
//
//  How a settings page is laid out: sections, groups and rows. The controls in
//  them are the app's own (Components/).
//

import SwiftUI

enum SettingsMetrics {
    /// The panel, and the menu it stands on.
    static let width: CGFloat = 640
    static let height: CGFloat = 530
    static let radius = DialogMetrics.radius
    /// Height of a row with two lines; with one.
    static let row: CGFloat = 52
    static let compactRow: CGFloat = 44
    static let rowInset: CGFloat = 14
    static let groupRadius: CGFloat = 14
    static let pageInset: CGFloat = 20
    /// Between sections; between a section's title and its group.
    static let sectionSpacing: CGFloat = 18
    static let labelSpacing: CGFloat = 8
    /// Between groups that belong together.
    static let groupSpacing: CGFloat = 10
}

// MARK: - Sections and rows

struct SettingsSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(MagpieTheme.floatingMuted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A title, optionally with an action at its right, and a group of rows.
struct SettingsSection<Accessory: View, Content: View>: View {
    let title: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.labelSpacing) {
            HStack(spacing: 8) {
                SettingsSectionLabel(title)
                Spacer(minLength: 8)
                accessory
            }
            .frame(height: 18)
            SettingsGroup { content }
        }
    }
}

extension SettingsSection where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous)
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(ControlColor.glassGroup))
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(ControlColor.line)
            .frame(height: 0.5)
            .padding(.horizontal, SettingsMetrics.rowInset)
    }
}

/// Title, explanation and a control at the right. A compact row has both texts
/// on one line.
struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle = ""
    var isCompact = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 16) {
            let layout = isCompact
                ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
            layout {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(ControlColor.ink)
                    .lineLimit(1)
                    .layoutPriority(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: isCompact ? 13 : 12))
                        .foregroundStyle(MagpieTheme.floatingMuted)
                        .lineLimit(isCompact ? 1 : 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, 8)
        .frame(minHeight: isCompact ? SettingsMetrics.compactRow : SettingsMetrics.row)
    }
}

/// A line of state, with a small light when there is something to signal.
struct StatusText: View {
    let text: String
    var dot: Color?
    var tint = MagpieTheme.floatingMuted

    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
    }
}
