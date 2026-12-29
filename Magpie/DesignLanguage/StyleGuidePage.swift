//
//  StyleGuidePage.swift
//  Magpie
//
//  The guide laid out like a page of Settings: titled groups of rows, a control
//  or a sample at the right. (Cape → "Settings and dialogs, Golden Gate" → A1)
//

import SwiftUI
import AppKit

// MARK: - Group and row

/// `SettingsSection` with an optional title.
struct GuideGroup<Accessory: View, Content: View>: View {
    var title: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        if let title {
            SettingsSection(title: title, accessory: { accessory }, content: { content })
        } else {
            SettingsGroup { content }
        }
    }
}

extension GuideGroup where Accessory == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

/// `SettingsRow` for text to read: a step smaller, and never cut off.
struct GuideRow<Leading: View, Trailing: View>: View {
    let title: String
    var text = ""
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(StyleGuidePage.inline(title))
                    .font(.system(size: 13))
                    .foregroundStyle(ControlColor.ink)
                if !text.isEmpty {
                    Text(StyleGuidePage.inline(text))
                        .font(.system(size: 12))
                        .foregroundStyle(MagpieTheme.floatingMuted)
                }
            }
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, 9)
        .frame(minHeight: text.isEmpty ? 40 : 48)
    }
}

extension GuideRow where Leading == EmptyView {
    init(title: String, text: String = "", @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, text: text, leading: { EmptyView() }, trailing: trailing)
    }
}

extension GuideRow where Leading == EmptyView, Trailing == EmptyView {
    init(title: String, text: String = "") {
        self.init(title: title, text: text, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

// MARK: - One page of the guide

/// Lays a section out by what it holds: colors as rows with their hex to copy,
/// labelled bullets as title and text, Do / Don't as two groups, tokens as code.
struct StyleGuidePage: View {
    let section: StyleGuide.Section

    private static let labelWidth: CGFloat = 124

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            if let rules = StyleGuide.rules(in: section) {
                ruleGroup("Do", rules.compactMap(\.yes), symbol: "checkmark.circle.fill", color: ControlColor.green)
                ruleGroup("Don't", rules.compactMap(\.no), symbol: "xmark.circle.fill", color: ControlColor.red)
            } else {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in view(for: group) }
            }
        }
        .textSelection(.enabled)
    }

    /// A heading and what stands under it; code is always alone.
    private struct Group {
        var title: String?
        var blocks: [StyleGuide.Block] = []
        var code: String?
    }

    private var groups: [Group] {
        var out: [Group] = [], title: String?
        for block in section.blocks {
            switch block {
            case .heading(let text): title = text
            case .code(let code):
                out.append(Group(title: title, code: code))
                title = nil
            default:
                if title == nil, let last = out.last, last.code == nil {
                    out[out.count - 1].blocks.append(block)
                } else {
                    out.append(Group(title: title, blocks: [block]))
                    title = nil
                }
            }
        }
        return out
    }

    @ViewBuilder
    private func view(for group: Group) -> some View {
        if let code = group.code {
            codeGroup(code, title: group.title)
        } else {
            GuideGroup(group.title) {
                ForEach(Array(group.blocks.enumerated()), id: \.offset) { i, block in
                    if i > 0 { SettingsDivider() }
                    row(for: block)
                }
            }
        }
    }

    @ViewBuilder
    private func row(for block: StyleGuide.Block) -> some View {
        switch block {
        case .bullet(let label?, let text): GuideRow(title: label, text: text)
        case .bullet(nil, let text), .paragraph(let text): GuideRow(title: text)
        case .table(let rows):
            if rows.contains(where: { !StyleGuide.hexCodes(in: $0.joined(separator: " ")).isEmpty }) {
                palette(rows)
            } else if rows.allSatisfy({ $0.count <= 2 }) {
                // Without the header: title and text say as much.
                divided(rows.dropFirst()) { GuideRow(title: $0.first ?? "", text: $0.dropFirst().first ?? "") }
            } else {
                table(rows)
            }
        case .heading, .code: EmptyView()
        }
    }

    private func divided<Item>(_ items: some Collection<Item>, @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
            if i > 0 { SettingsDivider() }
            row(item)
        }
    }

    // MARK: Palette

    private func palette(_ rows: [[String]]) -> some View {
        let entries = rows.enumerated().map { index, cells -> (index: Int, role: String, hexes: [String], usage: String) in
            let hexes = StyleGuide.hexCodes(in: cells.joined(separator: " "))
            let words = cells.enumerated().filter { i, cell in
                i == 0 || StyleGuide.hexCodes(in: cell).isEmpty
            }.map(\.element)
            return (index, words.first ?? "", hexes, words.dropFirst().filter { $0 != "—" && $0 != "-" }.joined(separator: " · "))
        }
        // The header row has no colors and is not a role; other rows can lack a
        // hex too ("not visible in the references").
        return divided(entries.filter { $0.index > 0 || !$0.hexes.isEmpty }) { entry in
            GuideRow(title: entry.role, text: entry.usage) {
                if !entry.hexes.isEmpty { swatch(entry.hexes) }
            } trailing: {
                ForEach(entry.hexes.prefix(3), id: \.self) { CopyButton(title: $0, text: $0).help("Copy \($0)") }
            }
        }
    }

    private func swatch(_ hexes: [String]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return HStack(spacing: 0) {
            ForEach(hexes, id: \.self) { Rectangle().fill(Color(hex: $0)) }
        }
        .frame(width: 30, height: 30)
        .clipShape(shape)
        .overlay(shape.strokeBorder(MagpieTheme.fg(0.14), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    // MARK: Table

    private func table(_ rows: [[String]]) -> some View {
        divided(Array(rows.enumerated())) { row in
            let isHeader = row.offset == 0
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                ForEach(Array(row.element.enumerated()), id: \.offset) { c, cell in
                    Text(Self.inline(cell))
                        .font(.system(size: !isHeader && c == 0 ? 13 : 12))
                        .foregroundStyle(!isHeader && c == 0 ? ControlColor.ink : MagpieTheme.floatingMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: c == 0 ? Self.labelWidth : 0,
                               maxWidth: c == 0 ? Self.labelWidth : .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, 9)
            .frame(minHeight: isHeader ? 32 : 40)
        }
    }

    // MARK: Do / Don't

    @ViewBuilder
    private func ruleGroup(_ title: String, _ rules: [String], symbol: String, color: Color) -> some View {
        if !rules.isEmpty {
            GuideGroup(title) {
                divided(rules) { rule in
                    GuideRow(title: rule) {
                        Image(systemName: symbol)
                            .font(.system(size: 14))
                            .foregroundStyle(color)
                            .accessibilityHidden(true)
                    } trailing: { EmptyView() }
                }
            }
        }
    }

    // MARK: Code

    private func codeGroup(_ code: String, title: String?) -> some View {
        GuideGroup(title: title ?? "For your project's stylesheet") {
            CopyButton(title: "Copy code", text: code, role: .quiet)
        } content: {
            Text(code)
                .font(.system(size: 11, design: .monospaced))
                .lineSpacing(3)
                .foregroundStyle(ControlColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(SettingsMetrics.rowInset)
        }
    }

    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
