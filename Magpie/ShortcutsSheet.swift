//
//  ShortcutsSheet.swift
//  Magpie
//
//  ⌘K / Help → Keyboard Shortcuts: every key and trackpad gesture on one card.
//  List only what works today. (Design: Cape → "Redesign flow" → 7.1)
//

import SwiftUI

struct ShortcutsSheet: View {
    @Environment(\.sheetDismiss) private var dismiss
    @AppStorage("screenshotHotKeyEnabled") private var screenshotOn = true
    @AppStorage("screenshotHotKeyDisplay") private var screenshotKeys = "⌘⇧7"
    @State private var contentHeight: CGFloat = 400

    private struct Row: Identifiable {
        let title: String
        let keys: [String]
        var id: String { title }
        init(_ title: String, _ keys: String...) { self.title = title; self.keys = keys }
    }

    private struct Section: Identifiable {
        let title: String
        let rows: [Row]
        var id: String { title }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Keyboard shortcuts")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    MenuGlyph(icon: .close, size: 12)
                        .foregroundStyle(MagpieTheme.floatingMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.microAnimated)
                .focusable(false)
                .accessibilityLabel("Close")
            }

            ScrollView {
                HStack(alignment: .top, spacing: 40) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, sections in
                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(sections, content: section)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            // As tall as its content, or scrolls in a short window.
            .frame(maxHeight: contentHeight)
        }
        .foregroundStyle(MagpieTheme.floatingInk)
        .sheetCard(width: 920)
    }

    private var columns: [[Section]] {
        [
            [
                Section(title: "Selecting", rows: [
                    Row("Move between cards", "←", "↑", "↓", "→"),
                    Row("Add one more", "⌘ click"),
                    Row("Select a range", "⇧ click"),
                    Row("Select all", "⌘ A"),
                    Row("Clear selection", "Esc"),
                ]),
                Section(title: "Open asset", rows: [
                    Row("Previous, next", "←", "→"),
                    Row("Zoom", "Pinch", "Double-click"),
                    Row("Move to Trash", "⌘ ⌫"),
                    Row("Close", "Esc"),
                ]),
            ],
            [
                Section(title: "With a card", rows: [
                    Row("Preview", "Space"),
                    Row("Open", "↩"),
                    Row("Copy", "⌘ C"),
                    Row("Move to Trash", "⌘ ⌫"),
                    Row("Undo", "⌘ Z"),
                    Row("To an app or a collection", "Drag"),
                ]),
                Section(title: "Board", rows: [
                    Row("Select", "V"),
                    Row("Rectangle, ellipse, triangle", "R", "E", "Y"),
                    Row("Line, arrow, elbow", "L", "A", "B"),
                    Row("Delete item", "⌫"),
                    Row("Undo, redo", "⌘ Z", "⇧ ⌘ Z"),
                ]),
            ],
            [Section(title: "Anywhere", rows: anywhere)],
        ]
    }

    private var anywhere: [Row] {
        var rows = [
            Row("Switch section", "⌘ 1", "⌘ 2", "⌘ 3"),
            Row("Back to collections", "⌘ ←"),
            Row("Search", "⌘ F"),
            Row("Add or create", "⌘ N"),
            Row("Paste into the library", "⌘ V"),
            Row("Change columns", "Pinch"),
            Row("Interface size", ZoomInKey.label.replacingOccurrences(of: "⌘", with: "⌘ "), "⌘ −", "⌘ 0"),
            Row("Settings", "⌘ ,"),
        ]
        if screenshotOn { rows.append(Row("Save a screenshot, any app", screenshotKeys.map(String.init).joined(separator: " "))) }
        rows.append(Row("This list", "⌘ K"))
        return rows
    }

    private func section(_ section: Section) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(section.title)
                .font(.system(size: FloatingMetrics.captionText, weight: .medium))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .padding(.bottom, 4)
            ForEach(section.rows) { row in
                HStack(spacing: 3) {
                    Text(row.title)
                        .font(.system(size: FloatingMetrics.panelText))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ForEach(row.keys, id: \.self) { KeyCap(text: $0) }
                }
                .frame(height: 29)
            }
        }
    }
}

private struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: FloatingMetrics.captionText))
            .foregroundStyle(MagpieTheme.floatingMuted)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(minWidth: 21, minHeight: 21)
            .background(MagpieTheme.floatingHighlight, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
