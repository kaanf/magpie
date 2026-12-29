//
//  AppearanceSettings.swift
//  Magpie
//
//  Settings → Appearance: theme, the library's cards, size and motion.
//  (18.2, 18.8, 18.10)
//

import SwiftUI
import SwiftData

struct AppearanceSettingsView: View {
    @AppStorage("uiZoom") private var uiZoom: Double = 1
    @AppStorage(MotionPreference.key) private var reduceMotion = MotionPreference.system.rawValue
    @AppStorage(MotionPreference.dustKey) private var dustOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            ThemePicker()
            CardsSection()
            SettingsSection("Interface") {
                SettingsRow(title: "Size", subtitle: "⌘+ and ⌘−, or ⌘0 to reset", isCompact: true) {
                    ValueStepper(value: "\(zoomPercent)%", name: "interface size") { step($0 ? 10 : -10) }
                }
                SettingsDivider()
                SettingsRow(title: "Reduce motion", subtitle: "Auto follows your Mac", isCompact: true) {
                    Segments(options: [("Auto", MotionPreference.system.rawValue), ("On", MotionPreference.on.rawValue),
                                       ("Off", MotionPreference.off.rawValue)],
                             selection: $reduceMotion)
                }
                SettingsDivider()
                // `reduceMotion` is read above, so this follows the choice.
                let isReduced = MotionPreference.isReduced
                SettingsRow(title: "Dust effect", subtitle: isReduced ? "Paused while motion is reduced" : "Deleted cards crumble away",
                            isCompact: true) {
                    MagpieSwitch(isOn: $dustOn)
                        .disabled(isReduced)
                        .accessibilityLabel("Dust effect")
                }
            }
        }
    }

    private var zoomPercent: Int { Int((uiZoom * 100).rounded()) }

    /// Same steps and limits as the View menu's Zoom In / Zoom Out.
    private func step(_ delta: Int) {
        uiZoom = Double(min(max(zoomPercent + delta, 70), 160)) / 100
    }
}

// MARK: - Cards

/// Reads the sliders' values itself, so moving one redraws only this.
private struct CardsSection: View {
    @Bindable private var cards = CardAppearance.shared
    @Bindable private var columns = GridColumns.shared

    var body: some View {
        SettingsSection(title: "Library cards") {
            if !cards.isDefault {
                TextButton(title: "Reset") { cards.reset() }
                    .help("Back to the usual spacing and corners")
            }
        } content: {
            SettingsRow(title: "Columns", subtitle: "Or pinch the library", isCompact: true) {
                StepSlider(name: "Columns", value: $columns.count,
                               range: Double(GridColumns.range.lowerBound)...Double(GridColumns.range.upperBound))
            }
            SettingsDivider()
            SettingsRow(title: "Spacing", subtitle: "Tightens as you add columns", isCompact: true) {
                StepSlider(name: "Spacing", value: $cards.spacing, range: CardAppearance.spacingRange)
            }
            SettingsDivider()
            SettingsRow(title: "Corners", subtitle: "From square to round", isCompact: true) {
                StepSlider(name: "Corners", value: $cards.radius, range: CardAppearance.radiusRange)
            }
        }
    }
}

// MARK: - Theme

private struct ThemePicker: View {
    @Environment(\.modelContext) private var modelContext
    @State private var pictures: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.labelSpacing) {
            SettingsSectionLabel("Theme").frame(height: 18)
            HStack(spacing: 14) {
                ForEach([ThemeMode.system, .light, .dark], id: \.self) { mode in
                    choice(mode)
                }
            }
        }
        .onAppear {
            pictures = LibraryPictures.latest(ThemePreview.pictureCount, in: LibraryManager.activeLibraryID, context: modelContext)
        }
    }

    private func choice(_ mode: ThemeMode) -> some View {
        let isSelected = ThemeStore.shared.mode == mode
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { ThemeStore.shared.setMode(mode) } label: {
            VStack(spacing: 8) {
                preview(mode)
                    .frame(height: 92)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(ControlColor.line, lineWidth: 0.5) }
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .inset(by: -5)
                                .strokeBorder(ControlColor.ink, lineWidth: 2)
                        }
                    }
                Text(mode.shortTitle)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? ControlColor.ink : MagpieTheme.floatingMuted)
                    .frame(height: 18)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mode.shortTitle) theme")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private func preview(_ mode: ThemeMode) -> some View {
        switch mode {
        case .light: ThemePreview(pictures: pictures, isDark: false)
        case .dark: ThemePreview(pictures: pictures, isDark: true)
        case .system:
            ThemePreview(pictures: pictures, isDark: false)
                .overlay {
                    ThemePreview(pictures: pictures, isDark: true)
                        .mask {
                            HStack(spacing: 0) { Color.clear; Color.black }
                        }
                }
        }
    }
}

/// The library in small, with the user's latest pictures and card settings.
private struct ThemePreview: View {
    let pictures: [String]
    let isDark: Bool

    /// Heights of the cards, by column. The last one runs off the bottom edge.
    private static let columns: [[CGFloat]] = [[33, 26], [25, 36], [27, 60]]
    static let pictureCount = 6
    /// A column here to one in the window.
    private static let scale = 0.32

    var body: some View {
        let cards = CardAppearance.shared
        let gap = cards.spacing * Self.scale
        HStack(alignment: .top, spacing: gap) {
            ForEach(Self.columns.indices, id: \.self) { column in
                VStack(spacing: gap) {
                    ForEach(Self.columns[column].indices, id: \.self) { row in
                        picture(row * Self.columns.count + column)
                            .frame(height: Self.columns[column][row])
                            .clipShape(RoundedRectangle(cornerRadius: cards.radius * Self.scale, style: .continuous))
                    }
                }
            }
        }
        .padding([.horizontal, .top], 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(isDark ? Color(red: 20/255, green: 20/255, blue: 21/255) : Color(white: 246/255))
        .overlay(alignment: .bottom) {
            Capsule()
                .fill(isDark ? Color(red: 42/255, green: 42/255, blue: 45/255) : .white)
                .strokeBorder(isDark ? Color.white.opacity(0.2) : .clear, lineWidth: 0.5)
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                .frame(width: 64, height: 14)
                .padding(.bottom, 12)
        }
        .clipped()
    }

    @ViewBuilder private func picture(_ index: Int) -> some View {
        let tint = isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
        if pictures.indices.contains(index) {
            Color.clear
                .overlay { CachedImageView(relativePath: pictures[index], maxSize: 200, contentMode: .fill, placeholderTint: tint) }
                .clipped()
        } else {
            tint
        }
    }
}

// MARK: - Pictures

/// A library's newest pictures, for the small previews in the settings.
enum LibraryPictures {
    static func latest(_ count: Int, in libraryID: UUID?, context: ModelContext) -> [String] {
        var request = FetchDescriptor<AssetItem>(
            predicate: #Predicate { $0.libraryID == libraryID && !$0.isTrash },
            sortBy: [SortDescriptor(\.dateAdded, order: .reverse)])
        // Some of them may have no picture.
        request.fetchLimit = count * 5
        let assets = (try? context.fetch(request)) ?? []
        return Array(assets.lazy.filter(\.hasPicture).map(\.relativeFilePath).prefix(count))
    }
}
