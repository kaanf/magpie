//
//  StyleGuidePage.swift
//  Magpie
//

import SwiftUI
import AppKit

// MARK: - One page of the guide

/// Lays a section out by what it holds: colors as swatch cards, labelled
/// bullets as spec rows, Do / Don't in two columns, tokens as copyable code.
struct StyleGuidePage: View {
    let section: StyleGuide.Section

    @State private var copied: String?

    private static let labelWidth: CGFloat = 124

    var body: some View {
        Group {
            if let rules = StyleGuide.rules(in: section) {
                rulesView(rules)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                        view(for: block)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { copied = nil }
        }
    }

    @ViewBuilder
    private func view(for block: StyleGuide.Block) -> some View {
        switch block {
        case .heading(let text):
            Text(Self.inline(text))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(ControlColor.ink)
                .padding(.top, 6)
        case .bullet(let label?, let text):
            specRow(label, text)
        case .bullet(nil, let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(MagpieTheme.fg(0.35)).frame(width: 4, height: 4)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                bodyText(text)
            }
        case .paragraph(let text):
            bodyText(text)
        case .table(let rows):
            if rows.contains(where: { !StyleGuide.hexCodes(in: $0.joined(separator: " ")).isEmpty }) {
                palette(rows)
            } else {
                table(rows)
            }
        case .code(let code):
            codeBlock(code)
        }
    }

    private func bodyText(_ text: String) -> some View {
        Text(Self.inline(text))
            .font(.system(size: 13))
            .lineSpacing(3)
            .foregroundStyle(ControlColor.ink.opacity(0.86))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 580, alignment: .leading)
    }

    private func specRow(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(Self.inline(label))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ControlColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: Self.labelWidth, alignment: .leading)
                bodyText(text)
                Spacer(minLength: 0)
            }
            hairline
        }
    }

    private var hairline: some View {
        Rectangle().fill(ControlColor.line).frame(height: 1)
    }

    // MARK: Palette

    private func palette(_ rows: [[String]]) -> some View {
        let entries = rows.map { cells -> (role: String, hexes: [String], usage: String) in
            let hexes = StyleGuide.hexCodes(in: cells.joined(separator: " "))
            let words = cells.enumerated().filter { i, cell in
                i == 0 || StyleGuide.hexCodes(in: cell).isEmpty
            }.map(\.element)
            return (words.first ?? "", hexes, words.dropFirst().filter { $0 != "—" && $0 != "-" }.joined(separator: " · "))
        }
        // The header row has no colors and is not a role; other rows without a
        // hex ("not visible in the references") are listed under the cards.
        let colors = entries.filter { !$0.hexes.isEmpty }
        let rest = entries.dropFirst().filter { $0.hexes.isEmpty }

        return VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 16, alignment: .top)], alignment: .leading, spacing: 20) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 0) {
                            ForEach(entry.hexes, id: \.self) { swatch($0, showsHex: entry.hexes.count < 3) }
                        }
                        .frame(height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(MagpieTheme.fg(0.14), lineWidth: 0.5))
                        .padding(.bottom, 4)
                        Text(Self.inline(entry.role))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(ControlColor.ink)
                        Text(Self.inline(entry.usage))
                            .font(.system(size: 12))
                            .lineSpacing(1.5)
                            .foregroundStyle(ControlColor.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ForEach(Array(rest.enumerated()), id: \.offset) { _, entry in
                specRow(entry.role, entry.usage)
            }
        }
    }

    private func swatch(_ hex: String, showsHex: Bool) -> some View {
        Button {
            NSPasteboard.general.setText(hex)
            copied = hex
        } label: {
            Rectangle().fill(Color(hex: hex))
                .overlay(alignment: .bottomLeading) {
                    Group {
                        if copied == hex {
                            showsHex ? Text("Copied") : Text(Image(systemName: "checkmark"))
                        } else if showsHex {
                            Text(hex)
                        }
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(ColorStrip.ink(on: hex))
                    .padding(9)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy \(hex)")
        .accessibilityLabel("Copy \(hex)")
    }

    // MARK: Table

    private func table(_ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, cells in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { c, cell in
                        Text(Self.inline(cell))
                            .font(.system(size: i == 0 ? 12 : 13, weight: i > 0 && c == 0 ? .medium : .regular))
                            .foregroundStyle(i == 0 ? ControlColor.muted : ControlColor.ink.opacity(c == 0 ? 1 : 0.86))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: c == 0 ? Self.labelWidth : 0,
                                   maxWidth: c == 0 ? Self.labelWidth : .infinity, alignment: .leading)
                    }
                }
                hairline
            }
        }
        .padding(.top, 6)
    }

    // MARK: Do / Don't

    private func rulesView(_ rules: [(yes: String?, no: String?)]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(rules.enumerated()), id: \.offset) { i, rule in
                if i > 0 { hairline }
                HStack(alignment: .top, spacing: 24) {
                    ruleCell(rule.yes, allowed: true)
                    ruleCell(rule.no, allowed: false)
                }
            }
        }
    }

    private func ruleCell(_ text: String?, allowed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            if let text {
                Image(systemName: allowed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(allowed ? ControlColor.green : ControlColor.red)
                    .accessibilityLabel(allowed ? "Do" : "Don't")
                bodyText(text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Code

    private func codeBlock(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Paste into your project's stylesheet.")
                    .font(.system(size: 13))
                    .foregroundStyle(ControlColor.muted)
                Spacer()
                CopyButton(title: "Copy code", text: code, role: .quiet)
            }
            Text(code)
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(3)
                .foregroundStyle(ControlColor.ink.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ControlColor.group))
        }
    }

    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
