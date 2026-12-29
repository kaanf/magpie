//
//  ShortcutsSheet.swift
//  Magpie
//
//  ⌘K / Help → Keyboard Shortcuts: every key and trackpad gesture on one card.
//  List only what works today. (Design: DialogCard.swift)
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
        VStack(spacing: 0) {
            DialogTitleBar(title: "Keyboard shortcuts", onClose: { dismiss() })
            ScrollView {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, sections in
                        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                            ForEach(sections, content: section)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 2)
                .padding(.bottom, 24)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            // As tall as its content, or scrolls in a short window.
            .frame(maxHeight: contentHeight)
        }
        .foregroundStyle(MagpieTheme.floatingInk)
        .sheetCard(width: 960)
    }

    private var columns: [[Section]] {
        [
            [
                Section(title: "Selecting", rows: [
                    Row("Move between saves", "←", "↑", "↓", "→"),
                    Row("Add one more", "⌘ click"),
                    Row("Select a range", "⇧ click"),
                    Row("Select all", "⌘ A"),
                    Row("Clear selection", "Esc"),
                ]),
                Section(title: "With a save open", rows: [
                    Row("Previous, next", "←", "→"),
                    Row("Zoom", "Pinch", "Double-click"),
                    Row("Remove background", "B"),
                    Row("Move to Trash", "⌘ ⌫"),
                    Row("Close", "Esc"),
                ]),
            ],
            [
                Section(title: "With a selected save", rows: [
                    Row("Preview", "Space"),
                    Row("Open", "↩"),
                    Row("Copy", "⌘ C"),
                    Row("Remove from its collection", "⌫"),
                    Row("Move to Trash", "⌘ ⌫"),
                    Row("Undo, redo", "⌘ Z", "⇧ ⌘ Z"),
                    Row("To an app or a collection", "Drag"),
                ]),
            ],
            [Section(title: "Anywhere", rows: anywhere)],
        ]
    }

    private var anywhere: [Row] {
        var rows = [
            Row("Switch section", "⌘ 1", "⌘ 2"),
            Row("Open the trash", "⌘ 3"),
            Row("Empty the trash", "⇧ ⌘ ⌫"),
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
        SettingsSection(section.title) {
            ForEach(section.rows) { row in
                if row.id != section.rows.first?.id { SettingsDivider() }
                HStack(spacing: 3) {
                    Text(row.title)
                        .font(.system(size: FloatingMetrics.panelText))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ForEach(row.keys, id: \.self) { KeyCap(text: $0) }
                }
                .padding(.horizontal, SettingsMetrics.rowInset)
                .frame(height: 34)
            }
        }
    }
}
