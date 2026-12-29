//
//  DesignLanguageSheet.swift
//  Magpie
//
//  A collection's design language: make one, wait for it, read it. The first two
//  are panels on the bottom menu (MenuDialog.swift), the guide needs more room
//  and is a dialog in the middle of the window.
//  (Design: Cape → "Settings and dialogs, Golden Gate" → C3.2; "Redesign flow" → 12.3–12.5)
//

import SwiftUI

/// The design language of one collection, while it is open.
@Observable
final class DesignLanguageSession: Identifiable {
    let collection: AssetCollection
    let assets: [AssetItem]
    let maker: DesignLanguageMaker
    /// It ended while the dialog was closed.
    private let onEndUnseen: (_ failed: Bool) -> Void

    let visuals: [AssetItem]
    /// The default one from Settings.
    let provider: AIProvider?
    /// The open section of the guide.
    var selection = 0
    @ObservationIgnored var isOnScreen = true

    init(collection: AssetCollection, assets: [AssetItem], maker: DesignLanguageMaker, onEndUnseen: @escaping (Bool) -> Void) {
        self.collection = collection
        self.assets = assets
        self.maker = maker
        self.onEndUnseen = onEndUnseen
        visuals = DesignLanguageExtractor.visualAssets(assets)
        provider = AIClient.chatProviders.first
    }

    var markdown: String { collection.designLanguage ?? "" }
    var isRunning: Bool { maker.running.contains(collection.id) }
    var showsGuide: Bool { !isRunning && !markdown.isEmpty }
    var error: String? { maker.errors[collection.id] }

    var imagePhrase: String {
        let total = visuals.count, used = min(total, DesignLanguageExtractor.maxImages)
        if used < total { return "\(used) of \(total) images" }
        return total == 1 ? "1 image" : "\(total) images"
    }

    func create() {
        guard let provider else { return }
        selection = 0
        maker.start(collection, assets: assets, provider: provider) { [self] failed in
            if !isOnScreen { onEndUnseen(failed) }
        }
    }
}

private struct DesignErrorLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(ControlColor.warning)
            .lineLimit(4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - On the bottom menu

struct DesignLanguagePanel: View {
    let session: DesignLanguageSession

    var body: some View {
        if session.isRunning {
            ReadingView(visuals: DesignLanguageExtractor.picked(from: session.visuals),
                        colors: DesignLanguageExtractor.distinctColors(in: session.assets, limit: 6),
                        title: "Reading \(session.imagePhrase)…")
                .dialogPanel(width: DialogMetrics.design)
                .transition(.opacity)
        } else {
            create
                .dialogPanel(width: DialogMetrics.design)
                .transition(.opacity)
        }
    }

    private var create: some View {
        let isEmpty = session.visuals.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            ReferenceFan(items: session.visuals)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)
            Text(isEmpty ? "Nothing to look at yet" : "Turn these images into a design language")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
                .accessibilityAddTraits(.isHeader)
            Text(isEmpty
                 ? "Add a few images or web links to this collection first."
                 : "Colors, type, spacing and shapes from \(session.imagePhrase), written so your agent can build in the same style.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(MagpieTheme.floatingMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            if let error = session.error { DesignErrorLine(text: error).padding(.top, 10) }
        }
    }
}

struct DesignLanguageMenu: View {
    let session: DesignLanguageSession
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if session.isRunning {
                PillButton(title: "Stop", role: .quiet, fills: true) { session.maker.stop(session.collection) }
                PillButton(title: "Close", fills: true, action: onClose)
            } else {
                PillButton(title: "Cancel", role: .quiet, fills: true, action: onClose)
                if session.visuals.isEmpty || session.provider != nil {
                    PillButton(title: "Create", fills: true) { session.create() }.disabled(session.visuals.isEmpty)
                } else {
                    PillButton(title: "Open AI settings", fills: true) {
                        onClose()
                        InspectorModel.openAISettings()
                    }
                }
            }
        }
        .dialogMenu(width: DialogMetrics.design)
    }
}

// MARK: - The guide

/// In the middle of the window. (Cape → "Settings and dialogs, Golden Gate" → A1)
struct DesignLanguageSheet: View {
    @Bindable var session: DesignLanguageSession

    @Environment(\.sheetDismiss) private var dismiss
    @State private var question: Question?

    private var collection: AssetCollection { session.collection }
    private var visuals: [AssetItem] { session.visuals }
    private var markdown: String { session.markdown }

    var body: some View {
        // The guide needs to know how much window there is, so it never runs
        // past the edges of a small one.
        GeometryReader { geo in
            guide
                .windowSheet(item: $question) { asked in
                    QuestionCard(question: asked) { question = nil }
                }
                .frame(height: max(320, min(540, geo.size.height)))
                .sheetCard(width: 760)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var guide: some View {
        let sections = StyleGuide.sections(in: markdown)
        let index = min(session.selection, max(0, sections.count - 1))
        return HStack(spacing: 0) {
            sidebar(sections, selected: index)
            Rectangle().fill(ControlColor.line).frame(width: 0.5)
            VStack(spacing: 0) {
                DialogTitleBar(title: sections[index].name, isCompact: true, onClose: { dismiss() }) {
                    CopyButton(title: "Copy Markdown", text: markdown, role: .quiet)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let error = session.error { DesignErrorLine(text: error) }
                        if index == 0 {
                            StyleGuideOverview(sections: sections, visuals: visuals)
                        } else {
                            StyleGuidePage(section: sections[index])
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 2)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(index) // every page opens at its top
            }
            // Long text: a little less of the page comes through than beside it.
            .background(MagpieTheme.floating.opacity(0.35))
        }
    }

    private func sidebar(_ sections: [StyleGuide.Section], selected: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(collection.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { i, section in
                        ListRow(title: section.name, icon: section.icon.symbol, tint: section.icon.tint,
                                isSelected: i == selected) { session.selection = i }
                    }
                }
            }
            HStack(spacing: 6) {
                SmallPill(title: "Create again", role: .quiet) { session.create() }
                    .disabled(visuals.isEmpty || session.provider == nil)
                    .help(session.provider == nil ? "Connect an AI provider in Settings first" : "")
                SmallPill(title: "Remove", role: .quiet) { askToRemove() }
            }
            .padding(.top, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(width: 196)
    }

    private func askToRemove() {
        question = Question(title: "Remove this design language?",
                            message: "It is deleted from \(collection.name). Your images stay.", confirm: "Remove") {
            withAnimation(MagpieTheme.uiMotion) {
                collection.designLanguage = nil
                collection.designLanguageDate = nil
            }
        }
    }
}

// MARK: - Overview

/// The style shown, not described: colors, type, a few controls, sizes.
private struct StyleGuideOverview: View {
    let sections: [StyleGuide.Section]
    let visuals: [AssetItem]

    var body: some View {
        let look = StyleGuide.look(of: sections)
        let (headline, text, blocks) = lead
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            if let headline {
                GuideGroup("Summary") { GuideRow(title: headline, text: text) }
            }
            if !blocks.isEmpty { StyleGuidePage(section: .init(title: "", blocks: blocks)) }
            if !look.colors.isEmpty {
                GuideGroup("Palette") {
                    ColorStrip(swatches: look.colors.prefix(6).map { .init(hex: $0.hex, name: $0.role) }, height: 72, radius: SettingsMetrics.groupRadius)
                }
            }
            samples(look)
            references
        }
    }

    /// The mood paragraph: its first sentence as the title when it is short.
    private var lead: (title: String?, text: String, rest: [StyleGuide.Block]) {
        let blocks = sections.first?.blocks ?? []
        guard case .paragraph(let text)? = blocks.first, let end = text.range(of: ". "),
              text.distance(from: text.startIndex, to: end.lowerBound) <= 80 else { return (nil, "", blocks) }
        return (String(text[..<end.lowerBound]), String(text[end.upperBound...]), Array(blocks.dropFirst()))
    }

    @ViewBuilder
    private func samples(_ look: StyleGuide.Look) -> some View {
        let fonts = [look.headingFont, look.bodyFont].compactMap(\.self)
        let accent = look.color("accent", "primary", not: "text")
        if !fonts.isEmpty || accent != nil || !look.spacing.isEmpty || !look.radii.isEmpty {
            GuideGroup("Style") {
                if !fonts.isEmpty {
                    GuideRow(title: "Type", text: fonts.joined(separator: " and ")) {
                        Text("Quick brown fox")
                            .font(font(fonts[0], size: 19))
                            .foregroundStyle(ControlColor.ink)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                if let accent {
                    if !fonts.isEmpty { SettingsDivider() }
                    GuideRow(title: "Components", text: "In the accent color") { controls(look, accent: accent) }
                }
                if !look.spacing.isEmpty {
                    if !fonts.isEmpty || accent != nil { SettingsDivider() }
                    GuideRow(title: "Spacing", text: list(look.spacing)) {
                        marks(look.spacing) { size in
                            RoundedRectangle(cornerRadius: 2).fill(ControlColor.blue.opacity(0.3))
                                .frame(width: min(size, 28), height: min(size, 28))
                        }
                    }
                }
                if !look.radii.isEmpty {
                    if !fonts.isEmpty || accent != nil || !look.spacing.isEmpty { SettingsDivider() }
                    GuideRow(title: "Corners", text: list(look.radii)) {
                        marks(look.radii) { size in
                            UnevenRoundedRectangle(topLeadingRadius: min(size, 28), style: .continuous)
                                .strokeBorder(ControlColor.ink.opacity(0.7), lineWidth: 1.5)
                                .frame(width: 28, height: 28)
                        }
                    }
                }
            }
        }
    }

    /// A button and a field in the guide's own colors and corners.
    private func controls(_ look: StyleGuide.Look, accent: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(look.radii.first ?? 6, 16), style: .continuous)
        return HStack(spacing: 8) {
            Text("Button")
                .foregroundStyle(ColorStrip.ink(on: accent))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(shape.fill(Color(hex: accent)))
            Text("Text field")
                .foregroundStyle((look.color("muted") ?? look.color("text")).map { Color(hex: $0) } ?? .gray)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background {
                    shape.fill(Color(hex: look.color("surface", "background") ?? "#FFFFFF"))
                    shape.strokeBorder(look.color("border").map { Color(hex: $0) } ?? ControlColor.line, lineWidth: 1)
                }
        }
        .font(font(look.bodyFont, size: 12))
        .lineLimit(1)
        .fixedSize()
    }

    private func marks(_ values: [CGFloat], @ViewBuilder mark: @escaping (CGFloat) -> some View) -> some View {
        HStack(spacing: 10) { ForEach(spread(values), id: \.self) { mark($0) } }
    }

    /// "8, 16, 24 and 48 px"
    private func list(_ values: [CGFloat]) -> String {
        let numbers = spread(values).map { Double($0).formatted(FloatingPointFormatStyle<Double>().precision(.fractionLength(0...1))) }
        guard let last = numbers.last, numbers.count > 1 else { return "\(numbers.first ?? "") px" }
        return "\(numbers.dropLast().joined(separator: ", ")) and \(last) px"
    }

    /// Four of a longer scale, first and last included.
    private func spread(_ values: [CGFloat]) -> [CGFloat] {
        guard values.count > 4 else { return values }
        return (0..<4).map { values[$0 * (values.count - 1) / 3] }
    }

    /// The font itself when this Mac has it.
    private func font(_ family: String?, size: CGFloat) -> Font {
        guard let family, NSFontManager.shared.availableFontFamilies.contains(family) else { return .system(size: size) }
        return .custom(family, size: size)
    }

    @ViewBuilder private var references: some View {
        if !visuals.isEmpty {
            let shown = DesignLanguageExtractor.picked(from: visuals)
            GuideGroup("From \(shown.count) \(shown.count == 1 ? "image" : "images")") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                    ForEach(shown) { ReferenceThumb(item: $0).frame(height: 54) }
                }
                .padding(12)
            }
        }
    }
}

// MARK: - Reading

/// What is being looked at and what will come out. The answer arrives in one
/// piece, so nothing here pretends to be a step that is already done.
private struct ReadingView: View {
    let visuals: [AssetItem]
    let colors: [String]
    let title: String

    @State private var isFaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(visuals.prefix(8)) { ReferenceThumb(item: $0).frame(maxWidth: 64).frame(height: 44) }
            }
            .padding(.bottom, 18)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ControlColor.ink)
            Text("Usually under a minute. Close this and it keeps going.")
                .font(.system(size: 13))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .padding(.top, 5)
                .padding(.bottom, 16)
            if !colors.isEmpty {
                row("Colors") {
                    HStack(spacing: 5) {
                        ForEach(colors, id: \.self) { hex in
                            Circle().fill(Color(hex: hex))
                                .overlay { Circle().strokeBorder(ControlColor.line, lineWidth: 0.5) }
                                .frame(width: 16, height: 16)
                        }
                    }
                }
            }
            ForEach(Array(zip(["Type", "Spacing", "Shapes", "Components"], [190.0, 130, 160, 210])), id: \.0) { name, width in
                row(name) {
                    Capsule().fill(ControlColor.fill).frame(width: width, height: 9).opacity(isFaded ? 0.35 : 1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { withAnimation(MagpieTheme.pulse) { isFaded = true } }
    }

    private func row(_ name: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .frame(width: 104, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        .frame(height: 30)
    }
}

// MARK: - Pictures

private struct ReferenceThumb: View {
    let item: AssetItem

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        // The color sets the size, so a wide image can't stretch its cell.
        Color.clear
            .overlay(CachedImageView(relativePath: item.relativeFilePath, maxSize: 200, contentMode: .fill,
                                     placeholderTint: ControlColor.fill))
            .clipShape(shape)
            .overlay(shape.strokeBorder(ControlColor.line, lineWidth: 0.5))
            .help(item.title)
    }
}

/// Up to five of the collection's images, fanned out like prints on a desk.
private struct ReferenceFan: View {
    let items: [AssetItem]

    var body: some View {
        let shown = Array(items.prefix(5))
        let middle = Double(shown.count - 1) / 2
        if shown.isEmpty {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40, weight: .ultraLight))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .frame(height: 100)
        } else {
            ZStack {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                    let step = Double(i) - middle
                    CachedImageView(relativePath: item.relativeFilePath, maxSize: 400, contentMode: .fill,
                                    placeholderTint: ControlColor.fill)
                        .frame(width: 104, height: 126)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).inset(by: -2).strokeBorder(.white, lineWidth: 2) }
                        .elevation(.mid)
                        .rotationEffect(.degrees(step * 5))
                        .offset(x: step * 70, y: step * step * 2.7 - 3)
                        // The middle one lies on top.
                        .zIndex(-abs(step))
                }
            }
            .frame(height: 146)
            .accessibilityHidden(true)
        }
    }
}
