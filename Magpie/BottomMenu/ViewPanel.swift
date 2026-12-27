//
//  ViewPanel.swift
//  Magpie
//
//  Above the bottom menu, from the library's icon: how the grid looks and what
//  it shows. (Design: Cape → "Redesign flow" → 1.4)
//

import SwiftUI

struct ViewPanel: View {
    @Binding var options: LibraryViewOptions
    let onColumns: (Int) -> Void
    let libraries: [Library]
    let activeLibraryID: UUID?
    let onLibrary: (Library) -> Void
    let onSettings: () -> Void

    static let width: CGFloat = 340
    private static let labelWidth: CGFloat = 70

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if libraries.count > 1 {
                row("Library") { libraryPicker }
            }
            row("Columns") {
                ColumnsSlider(range: GridColumns.range, onChange: onColumns)
            }
            // The words, not their capsules, line up with the other rows.
            row("Show") {
                Segments(options: SidebarCategory.allCases.map { ($0.rawValue, $0) }, selection: $options.category)
                    .padding(.leading, -ControlMetrics.choiceInset)
            }
            row("Sort") {
                Segments(options: SortOrder.allCases.map { ($0.rawValue, $0) }, selection: $options.sort)
                    .padding(.leading, -ControlMetrics.choiceInset)
            }
            row("Color") {
                ColorDots(selected: options.color) { color in
                    withAnimation(MagpieTheme.uiMotion) { options.color = options.color == color ? nil : color }
                }
            }
            row("Theme") {
                Segments(options: [ThemeMode.system, .light, .dark].map { ($0.shortTitle, $0) },
                         selection: Binding { ThemeStore.shared.mode } set: { ThemeStore.shared.setMode($0) })
                    .padding(.leading, -ControlMetrics.choiceInset)
            }

            Rectangle()
                .fill(MagpieTheme.floatingDivider)
                .frame(height: 1)
                .padding(.vertical, 2)

            Button(action: onSettings) {
                HStack {
                    Text("Settings…")
                        .foregroundStyle(MagpieTheme.floatingInk)
                    Spacer()
                    Text("⌘,").foregroundStyle(MagpieTheme.floatingMuted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
        }
        .font(.system(size: FloatingMetrics.panelText))
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: Self.width)
        .floatingSurface(RoundedRectangle(cornerRadius: FloatingMetrics.panelRadius, style: .continuous))
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(title)
                .foregroundStyle(MagpieTheme.floatingMuted)
                .frame(width: Self.labelWidth, alignment: .leading)
            control()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: ControlMetrics.control)
    }

    private var libraryPicker: some View {
        PopUpMenu(title: libraries.first { $0.id == activeLibraryID }?.name ?? "Library") {
            ForEach(libraries) { library in
                Toggle(library.name, isOn: Binding(
                    get: { library.id == activeLibraryID },
                    set: { _ in onLibrary(library) }
                ))
            }
        }
    }
}

/// Reads the column count itself, so a pinch re-renders only this.
private struct ColumnsSlider: View {
    let range: ClosedRange<Int>
    let onChange: (Int) -> Void

    private let columns = GridColumns.shared

    var body: some View {
        StepSlider(name: "Columns", value: Binding { columns.count } set: { onChange(Int($0)) },
                   range: Double(range.lowerBound)...Double(range.upperBound), width: 192)
    }
}

extension ThemeMode {
    var shortTitle: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}
