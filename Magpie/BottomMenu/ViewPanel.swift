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
        VStack(alignment: .leading, spacing: 12) {
            if libraries.count > 1 {
                row("Library") { libraryPicker }
            }
            row("Columns") {
                ColumnsSlider(range: GridColumns.range, onChange: onColumns)
            }
            row("Show") {
                TextChoices(options: SidebarCategory.allCases, selection: options.category, title: \.rawValue) { category in
                    withAnimation(MagpieTheme.uiMotion) { options.category = category }
                }
            }
            row("Sort") {
                TextChoices(options: SortOrder.allCases, selection: options.sort, title: \.rawValue) { sort in
                    withAnimation(MagpieTheme.uiMotion) { options.sort = sort }
                }
            }
            row("Color") {
                ColorDots(selected: options.color) { color in
                    withAnimation(MagpieTheme.uiMotion) { options.color = options.color == color ? nil : color }
                }
            }
            row("Theme") {
                TextChoices(options: [ThemeMode.system, .light, .dark], selection: ThemeStore.shared.mode, title: \.shortTitle) {
                    ThemeStore.shared.setMode($0)
                }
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
        .frame(height: 20)
    }

    private var libraryPicker: some View {
        Menu {
            ForEach(libraries) { library in
                Toggle(library.name, isOn: Binding(
                    get: { library.id == activeLibraryID },
                    set: { _ in onLibrary(library) }
                ))
            }
        } label: {
            Text(libraries.first { $0.id == activeLibraryID }?.name ?? "Library")
                .font(.system(size: FloatingMetrics.panelText, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .tint(MagpieTheme.floatingInk)
        .fixedSize()
    }
}

/// Words side by side, the chosen one on a soft pill.
private struct TextChoices<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    let title: KeyPath<Option, String>
    private let inset: CGFloat = 8
    let onSelect: (Option) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button { onSelect(option) } label: {
                    Text(option[keyPath: title])
                        .fontWeight(.medium)
                        .foregroundStyle(isSelected ? MagpieTheme.floatingInk : MagpieTheme.floatingMuted)
                        .fixedSize()
                        .padding(.horizontal, inset)
                        .frame(height: 24)
                        .background {
                            if isSelected { Capsule().fill(MagpieTheme.floatingHighlight) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        // The words, not their pills, line up with the other rows.
        .padding(.leading, -inset)
    }
}

/// Reads the column count itself, so a pinch re-renders only this.
private struct ColumnsSlider: View {
    let range: ClosedRange<Int>
    let onChange: (Int) -> Void

    private let columns = GridColumns.shared
    private static let knob: CGFloat = 16

    var body: some View {
        let value = min(range.upperBound, max(range.lowerBound, Int(columns.count)))
        HStack(spacing: 12) {
            GeometryReader { geometry in
                let travel = max(1, geometry.size.width - Self.knob)
                let steps = CGFloat(range.count - 1)
                let x = travel * CGFloat(value - range.lowerBound) / steps
                ZStack(alignment: .leading) {
                    Capsule().fill(MagpieTheme.floatingTrack).frame(height: 3)
                    Capsule().fill(MagpieTheme.floatingInk).frame(width: x + Self.knob / 2, height: 3)
                    Circle()
                        .fill(Color.white)
                        .strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5)
                        .elevation(.low)
                        .frame(width: Self.knob, height: Self.knob)
                        .offset(x: x)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let step = ((drag.location.x - Self.knob / 2) / travel * steps).rounded()
                    let picked = range.lowerBound + Int(min(steps, max(0, step)))
                    if picked != Int(columns.count) { onChange(picked) }
                })
            }
            .frame(height: Self.knob)
            Text("\(value)")
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(MagpieTheme.floatingInk)
                .frame(minWidth: 16, alignment: .trailing)
        }
        .accessibilityElement()
        .accessibilityLabel("Columns")
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(range.upperBound, value + 1))
            case .decrement: onChange(max(range.lowerBound, value - 1))
            @unknown default: break
            }
        }
    }
}

private extension ThemeMode {
    var shortTitle: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}
