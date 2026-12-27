//
//  DesignLanguageSheet.swift
//  Magpie
//
//  A collection's design language: make one, wait for it, read it.
//  (Design: Cape → "Redesign flow" → 12.2–12.5)
//

import SwiftUI

/// Identifies which collection's design language is open.
struct DesignLanguageTarget: Identifiable {
    let name: String
    var id: String { name }
}

struct DesignLanguageSheet: View {
    let collection: AssetCollection
    let assets: [AssetItem]
    let maker: DesignLanguageMaker
    /// It ended while the dialog was closed.
    let onEndUnseen: (_ failed: Bool) -> Void

    @Environment(\.sheetDismiss) private var dismiss
    @State private var visuals: [AssetItem] = []
    @State private var providers: [AIProvider] = []
    @State private var providerID: String?
    @State private var selection = 0
    @State private var question: Question?
    @State private var presence = Presence()

    /// A reference, so a task started here can still tell when the view is gone.
    private final class Presence { var isOnScreen = true }

    private var markdown: String { collection.designLanguage ?? "" }
    private var provider: AIProvider? { providers.first { $0.id == providerID } ?? providers.first }
    private var error: String? { maker.errors[collection.id] }

    var body: some View {
        // The guide needs to know how much window there is, so it never runs
        // past the edges of a small one.
        GeometryReader { geo in
            Group {
                if maker.running.contains(collection.id) {
                    ReadingCard(visuals: DesignLanguageExtractor.picked(from: visuals),
                                colors: DesignLanguageExtractor.distinctColors(in: assets, limit: 6),
                                title: "Reading \(imagePhrase)…",
                                onStop: { maker.stop(collection) }, onClose: { dismiss() })
                        .sheetCard(width: 440, isSolid: false)
                } else if markdown.isEmpty {
                    createCard.sheetCard(width: 440, isSolid: false)
                } else {
                    guide
                        .windowSheet(item: $question) { asked in
                            QuestionCard(question: asked) { question = nil }
                        }
                        .frame(height: max(320, min(580, geo.size.height)))
                        .sheetCard(width: 820, padding: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            presence.isOnScreen = true
            visuals = DesignLanguageExtractor.visualAssets(assets)
            providers = AIClient.chatProviders
        }
        .onDisappear { presence.isOnScreen = false }
    }

    private var imagePhrase: String {
        let total = visuals.count, used = min(total, DesignLanguageExtractor.maxImages)
        if used < total { return "\(used) of \(total) images" }
        return total == 1 ? "1 image" : "\(total) images"
    }

    // MARK: Before there is one

    private var createCard: some View {
        VStack(spacing: 0) {
            ReferenceFan(items: visuals)
                .padding(.top, 8)
                .padding(.bottom, 20)
            Text(visuals.isEmpty ? "Nothing to look at yet" : "Turn these images into a design language")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ControlColor.ink)
                .multilineTextAlignment(.center)
            Text(visuals.isEmpty
                 ? "Add a few images or web links to this collection first."
                 : "Colors, type, spacing and shapes from \(imagePhrase), written so your agent can build in the same style.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(ControlColor.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .padding(.top, 7)
            if let error { errorLine(error).padding(.top, 12) }
            HStack(spacing: 8) {
                if !visuals.isEmpty, let provider { providerPicker(provider) }
                Spacer(minLength: 8)
                PillButton(title: "Cancel", role: .quiet) { dismiss() }
                if visuals.isEmpty || provider != nil {
                    PillButton(title: "Create") { create() }.disabled(visuals.isEmpty)
                } else {
                    PillButton(title: "Open AI settings") {
                        dismiss()
                        InspectorModel.openAISettings()
                    }
                }
            }
            .padding(.top, 24)
        }
    }

    private func providerPicker(_ current: AIProvider) -> some View {
        Menu {
            ForEach(providers) { provider in
                Button(ProviderBrand.shortName(provider)) { providerID = provider.id }
            }
        } label: {
            HStack(spacing: 7) {
                BrandLogo(name: current.id, size: 18)
                Text(ProviderBrand.shortName(current))
                    .font(.system(size: 13))
                    .foregroundStyle(ControlColor.ink)
                if providers.count > 1 {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(ControlColor.muted)
                }
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(providers.count < 2)
        .fixedSize()
        .accessibilityLabel("AI provider")
    }

    private func errorLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(ControlColor.warning)
            .lineLimit(4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func create() {
        guard let provider else { return }
        selection = 0
        maker.start(collection, assets: assets, provider: provider) { [presence, onEndUnseen] failed in
            if !presence.isOnScreen { onEndUnseen(failed) }
        }
    }

    // MARK: The guide

    private var guide: some View {
        let sections = StyleGuide.sections(in: markdown)
        let index = min(selection, max(0, sections.count - 1))
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(collection.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ControlColor.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                ForEach(Array(sections.enumerated()), id: \.offset) { i, section in
                    ListRow(title: section.name, isSelected: i == index) { selection = i }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 164)
            .frame(maxHeight: .infinity)
            .background(ControlColor.sidebar)

            VStack(spacing: 0) {
                ScrollView {
                    Group {
                        if index == 0 {
                            StyleGuideOverview(name: collection.name, sections: sections, visuals: visuals)
                        } else {
                            VStack(alignment: .leading, spacing: 18) {
                                Text(sections[index].name)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(ControlColor.ink)
                                StyleGuidePage(section: sections[index])
                            }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(index) // every page opens at its top
                Rectangle().fill(ControlColor.line).frame(height: 0.5)
                VStack(alignment: .leading, spacing: 10) {
                    if let error { errorLine(error) }
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
        .background(ControlColor.card)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            PillButton(title: "Create again", role: .quiet) { create() }
                .disabled(visuals.isEmpty || provider == nil)
                .help(provider == nil ? "Connect an AI provider in Settings first" : "")
            PillButton(title: "Remove", role: .quiet) { askToRemove() }
            Spacer(minLength: 0)
            CopyButton(largeTitle: "Copy Markdown", text: markdown)
            PillButton(title: "Done") { dismiss() }
        }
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
    let name: String
    let sections: [StyleGuide.Section]
    let visuals: [AssetItem]

    var body: some View {
        let look = StyleGuide.look(of: sections)
        let (headline, blocks) = lead
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(StyleGuidePage.inline(headline))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ControlColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                StyleGuidePage(section: .init(title: "", blocks: blocks))
            }
            if !look.colors.isEmpty {
                ColorStrip(swatches: look.colors.prefix(6).map { .init(hex: $0.hex, name: $0.role) }, height: 84, radius: 12)
            }
            samples(look)
            references
        }
    }

    /// The mood paragraph's first sentence as the headline when it is short.
    private var lead: (String, [StyleGuide.Block]) {
        let blocks = sections.first?.blocks ?? []
        guard case .paragraph(let text)? = blocks.first, let end = text.range(of: ". ") else { return (name, blocks) }
        let sentence = String(text[..<end.lowerBound])
        guard sentence.count <= 80 else { return (name, blocks) }
        return (sentence, [.paragraph(String(text[end.upperBound...]))] + blocks.dropFirst())
    }

    private func samples(_ look: StyleGuide.Look) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            if look.headingFont != nil || look.bodyFont != nil {
                sample("Type") {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Quick brown fox").font(font(look.headingFont ?? look.bodyFont, size: 24)).lineLimit(1)
                        Text([look.headingFont, look.bodyFont].compactMap(\.self).joined(separator: " and "))
                            .font(font(look.bodyFont, size: 12))
                            .foregroundStyle(ControlColor.muted)
                            .lineLimit(1)
                    }
                    .foregroundStyle(ControlColor.ink)
                }
            }
            if let accent = look.color("accent", "primary", not: "text") {
                sample("Components") { controls(look, accent: accent) }
            }
            if !look.spacing.isEmpty {
                sample("Spacing") { sizes(spread(look.spacing)) { size in
                    RoundedRectangle(cornerRadius: 2).fill(ControlColor.blue.opacity(0.3)).frame(width: min(size, 44), height: min(size, 44))
                } }
            }
            if !look.radii.isEmpty {
                sample("Corners") { sizes(spread(look.radii)) { size in
                    UnevenRoundedRectangle(topLeadingRadius: min(size, 40), style: .continuous)
                        .strokeBorder(ControlColor.ink.opacity(0.7), lineWidth: 1.5)
                        .frame(width: 40, height: 40)
                } }
            }
        }
    }

    private func sample(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(ControlColor.muted)
            Spacer(minLength: 0)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 118)
        .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ControlColor.group) }
    }

    /// A button and a field in the guide's own colors and corners.
    private func controls(_ look: StyleGuide.Look, accent: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(look.radii.first ?? 6, 16), style: .continuous)
        return HStack(spacing: 8) {
            Text("Button")
                .foregroundStyle(ColorStrip.ink(on: accent))
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(shape.fill(Color(hex: accent)))
            Text("Text field")
                .foregroundStyle((look.color("muted") ?? look.color("text")).map { Color(hex: $0) } ?? .gray)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background {
                    shape.fill(Color(hex: look.color("surface", "background") ?? "#FFFFFF"))
                    shape.strokeBorder(look.color("border").map { Color(hex: $0) } ?? ControlColor.line, lineWidth: 1)
                }
        }
        .font(font(look.bodyFont, size: 13))
        .lineLimit(1)
        .fixedSize()
    }

    private func sizes(_ values: [CGFloat], @ViewBuilder mark: @escaping (CGFloat) -> some View) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            ForEach(values, id: \.self) { value in
                VStack(spacing: 5) {
                    mark(value)
                    Text(Double(value).formatted(FloatingPointFormatStyle<Double>().precision(.fractionLength(0...1)))).font(.system(size: 11)).foregroundStyle(ControlColor.muted)
                }
            }
        }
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
            VStack(alignment: .leading, spacing: 9) {
                Text("From \(shown.count) \(shown.count == 1 ? "image" : "images")")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ControlColor.muted)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], spacing: 8) {
                    ForEach(shown) { ReferenceThumb(item: $0).frame(height: 58) }
                }
            }
        }
    }
}

// MARK: - Reading

/// What is being looked at and what will come out. The answer arrives in one
/// piece, so nothing here pretends to be a step that is already done.
private struct ReadingCard: View {
    let visuals: [AssetItem]
    let colors: [String]
    let title: String
    let onStop: () -> Void
    let onClose: () -> Void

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
                .foregroundStyle(ControlColor.muted)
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
            HStack(spacing: 8) {
                Spacer()
                PillButton(title: "Stop", role: .quiet, action: onStop)
                PillButton(title: "Close", action: onClose)
            }
            .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { withAnimation(MagpieTheme.pulse) { isFaded = true } }
    }

    private func row(_ name: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(ControlColor.muted)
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
                .foregroundStyle(ControlColor.muted)
                .frame(height: 100)
        } else {
            ZStack {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                    let step = Double(i) - middle
                    CachedImageView(relativePath: item.relativeFilePath, maxSize: 300, contentMode: .fill,
                                    placeholderTint: ControlColor.fill)
                        .frame(width: 80, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .elevation(.mid)
                        .rotationEffect(.degrees(step * 6))
                        .offset(x: step * 54, y: step * step * 5)
                }
            }
            .frame(height: 128)
            .accessibilityHidden(true)
        }
    }
}
