//
//  InspectorView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData
import AppKit

// MARK: - Color Constants

enum InspectorColors {
    static let background = MagpieTheme.viewerBackground
    static let cardBackground = MagpieTheme.viewerPanel
    static let fieldBackground = MagpieTheme.viewerField
    static let fieldBorder = MagpieTheme.viewerBorder
    static let primaryText = MagpieTheme.fg(1.0)
    static let secondaryText = MagpieTheme.fg(0.82)
    static let tertiaryText = MagpieTheme.fg(0.38)
    static let accentTeal = MagpieTheme.accent
    static let divider = MagpieTheme.fg(0.06)
    /// Section labels (#7D7D82).
    static let labelText = Color(red: 125/255, green: 125/255, blue: 130/255)
    /// Placeholder text in every inspector field (same grey as the labels).
    static let placeholder = labelText
    /// Pill / box fill and hairline.
    static let pillFill = MagpieTheme.fg(0.07)
    static let pillStroke = MagpieTheme.fg(0.08)
}

/// Pale-blue glass capsule used for the inspector's primary action.
struct AccentGlassCapsule: View {
    var body: some View {
        Capsule()
            .fill(MagpieTheme.accentGlass)
            .overlay(
                // Top shine and soft bottom shade, like the design's gel button.
                VStack(spacing: 0) {
                    Capsule()
                        .fill(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .frame(height: 10)
                        .padding(.horizontal, 14)
                        .padding(.top, 3)
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(LinearGradient(colors: [.clear, Color(red: 67/255, green: 90/255, blue: 135/255).opacity(0.28)], startPoint: .top, endPoint: .bottom))
                        .frame(height: 14)
                        .padding(.horizontal, 5)
                        .padding(.bottom, 2)
                }
            )
            .elevation(.low)
    }
}

struct InspectorView: View {
    @Binding var asset: AssetItem?

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \AssetCollection.dateAdded, order: .reverse) private var savedCollections: [AssetCollection]

    private var collectionNames: [String] { savedCollections.map(\.name) }

    @State private var dominantColors: [Color] = []
    @State private var colorHexes: [String] = []
    @State private var isLoadingColors = false
    @State private var showCopiedToast = false
    @State private var copiedHex = ""
    @State private var isNoteExpanded = false
    @State private var isGenerating = false
    @State private var genMessage: String? = nil
    @State private var isDescribing = false
    @State private var describeMessage: String? = nil

    var body: some View {
        Group {
            if let asset = asset {
                inspectorContent(for: asset)
            } else {
                emptyState
            }
        }
        .frame(minWidth: 300, idealWidth: 368, maxWidth: 368)
        .background(
            ZStack {
                // Glass panel: the material follows the theme, tinted by a
                // translucent wash (graphite in dark, white in light).
                Rectangle()
                    .fill(.ultraThinMaterial)
                MagpieTheme.adaptive(
                    light: Color.white.opacity(0.72),
                    dark: Color(red: 32/255, green: 32/255, blue: 36/255).opacity(0.72)
                )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(MagpieTheme.fg(0.14), lineWidth: 0.5)
        )
            }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "sidebar.right")
                .font(.system(size: 32, weight: .ultraLight))
                .foregroundStyle(InspectorColors.tertiaryText)
            Text("Select an item")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(InspectorColors.secondaryText)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Inspector Content

    private func inspectorContent(for asset: AssetItem) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack {
                    Text("Details")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(InspectorColors.primaryText)

                    Spacer()

                    Image(systemName: "info.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(MagpieTheme.gray(0.73))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(MagpieTheme.fg(0.08)))
                }

                // Preview with format badge
                thumbnailSection(for: asset)

                // Color Palette
                colorPaletteSection(for: asset)

                // Primary action: Visit Site for web links, Generate Variation
                // for bitmap media.
                if asset.assetType == .webLink {
                    visitSiteButton(for: asset)
                } else if (asset.assetType == .image || asset.assetType == .gif),
                          UserDefaults.standard.object(forKey: AIFeatures.variationKey) as? Bool ?? true {
                    generateVariationButton
                }

                // Name
                VStack(alignment: .leading, spacing: 0) {
                    sectionLabel("Name")
                    pillTextField(
                        text: Binding(
                            get: { asset.title },
                            set: { asset.title = $0 }
                        ),
                        placeholder: "Untitled"
                    )
                }

                // URL (+ the collapsed note right under it)
                VStack(alignment: .leading, spacing: 0) {
                    sectionLabel("URL")
                    pillTextField(
                        text: Binding(
                            get: { asset.sourceURL },
                            set: { asset.sourceURL = $0 }
                        ),
                        placeholder: "https://…",
                        icon: "link"
                    )
                    noteSection(for: asset)
                        .padding(.top, 10)
                        .padding(.leading, 4)
                }

                // Image Prompt
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 9, weight: .bold))
                        Text("Image prompt")
                            .font(.system(size: 11, weight: .semibold))
                            .textCase(.uppercase)
                            .tracking(0.66)

                        Spacer()

                        Button {
                            copyToClipboard(asset.prompt)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("Copy")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(MagpieTheme.gray(0.8))
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(MagpieTheme.fg(0.08)))
                        }
                        .buttonStyle(.microAnimated)
                        .disabled(asset.prompt.isEmpty)
                        .opacity(asset.prompt.isEmpty ? 0.45 : 1.0)
                        .help("Copy prompt")

                        Button {
                            describePrompt()
                        } label: {
                            Group {
                                if isDescribing {
                                    ProgressView().controlSize(.mini).tint(MagpieTheme.fg(1.0))
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                            }
                            .foregroundStyle(MagpieTheme.gray(0.8))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(MagpieTheme.fg(0.08)))
                        }
                        .buttonStyle(.microAnimated)
                        .disabled(isDescribing || asset.relativeFilePath.isEmpty)
                        .help("Let AI write a prompt for this image")
                    }
                    .foregroundStyle(InspectorColors.labelText)
                    .padding(.leading, 2)
                    .padding(.bottom, 7)

                    boxTextEditor(
                        text: Binding(
                            get: { asset.prompt },
                            set: { asset.prompt = $0 }
                        ),
                        placeholder: "No prompt yet. Write one, or let AI describe the image.",
                        minHeight: 72
                    )

                    if let describeMessage {
                        Text(describeMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(InspectorColors.labelText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                            .padding(.leading, 4)
                            .transition(.opacity)
                    }
                }

                // Collections — chips with × (an asset can be in several at once)
                ChipAssignSection(
                    icon: "folder",
                    title: "Collections",
                    values: Binding(
                        get: { asset.collectionNames },
                        set: { asset.setCollections($0) }
                    ),
                    options: collectionNames
                )

                // Tags
                TagsSection(asset: asset)

                // Date info
                HStack {
                    Text("Added")
                    Spacer()
                    Text(asset.dateAdded, style: .date)
                }
                .font(.system(size: 11))
                .foregroundStyle(InspectorColors.tertiaryText)
                .padding(.top, 4)
            }
            .padding(18)
        }
        .onAppear {
            if let currentAsset = self.asset {
                loadDominantColors(for: currentAsset)
            }
        }
        .onChange(of: self.asset) { oldValue, newValue in
            isNoteExpanded = false
            describeMessage = nil
            if let newValue = newValue {
                loadDominantColors(for: newValue)
            } else {
                dominantColors = []
                colorHexes = []
            }
        }
    }

    /// Asks the default AI provider to describe the image as a prompt.
    private func describePrompt() {
        guard let asset, !isDescribing else { return }
        isDescribing = true
        withAnimation { describeMessage = nil }
        Task {
            do {
                let prompt = try await AIClient.describePrompt(for: asset)
                asset.prompt = prompt
                isDescribing = false
            } catch {
                isDescribing = false
                withAnimation {
                    describeMessage = (error as? AIError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    // MARK: - Visit Site (web links)

    private func visitSiteButton(for asset: AssetItem) -> some View {
        Button {
            if let url = URL(string: asset.sourceURL), !asset.sourceURL.isEmpty {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "safari")
                    .font(.system(size: 13, weight: .semibold))
                Text("Visit site")
                    .font(.system(size: 14, weight: .semibold))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(MagpieTheme.accentGlassInk)
            .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(AccentGlassCapsule())
        }
        .buttonStyle(.microAnimated)
        .disabled(asset.sourceURL.isEmpty)
        .opacity(asset.sourceURL.isEmpty ? 0.4 : 1.0)
        .help("Open this website in your default browser")
    }

    // MARK: - Generate Variation (AI)

    private var generateVariationButton: some View {
        VStack(spacing: 6) {
            Button {
                generateVariation()
            } label: {
                HStack(spacing: 8) {
                    if isGenerating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(MagpieTheme.accentGlassInk)
                        Text("Generating…")
                            .font(.system(size: 14, weight: .semibold))
                    } else {
                        Image(systemName: "sparkle")
                            .font(.system(size: 12, weight: .bold))
                        Text("Generate variation")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .foregroundStyle(MagpieTheme.accentGlassInk)
                .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(AccentGlassCapsule())
            }
            .buttonStyle(.microAnimated)
            .disabled(isGenerating)
            .help("Generates a new image variation with your default AI provider")

            if let genMessage {
                Text(genMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(InspectorColors.tertiaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    /// Generates one AI variation of the current image and adds it to the library
    /// (same collection, prompt copied, tagged "variation").
    private func generateVariation() {
        guard let asset, !isGenerating else { return }
        isGenerating = true
        withAnimation { genMessage = nil }

        Task {
            do {
                let data = try await AIClient.generateVariation(of: asset)
                guard let image = NSImage(data: data) else { throw AIError.badResponse }
                let baseTitle = asset.title.isEmpty ? "Variation" : "\(asset.title) variation"
                guard let relPath = await FileManagerHelper.saveImageDataAsync(image.pngData() ?? data, baseName: baseTitle, ext: "png") else {
                    throw AIError.badResponse
                }
                var tags = asset.tags
                if !tags.contains("variation") { tags.append("variation") }
                let size = image.pixelSize
                let newAsset = AssetItem(
                    title: baseTitle,
                    relativeFilePath: relPath,
                    prompt: asset.prompt,
                    imageWidth: size.width,
                    imageHeight: size.height,
                    typeRaw: "image",
                    collectionNames: asset.collectionNames,
                    tags: tags
                )
                withAnimation(MagpieTheme.uiMotion) { modelContext.insert(newAsset) }
                ColorIndexer.shared.ensureColors(for: newAsset)

                isGenerating = false
                withAnimation { genMessage = "✓ Variation added to your library" }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    withAnimation { if genMessage?.hasPrefix("✓") == true { genMessage = nil } }
                }
            } catch {
                isGenerating = false
                withAnimation {
                    genMessage = (error as? AIError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    // MARK: - Note (collapsed by default)

    @ViewBuilder
    private func noteSection(for asset: AssetItem) -> some View {
        if asset.notes.isEmpty && !isNoteExpanded {
            Button {
                withAnimation(MagpieTheme.uiMotion) {
                    isNoteExpanded = true
                }
            } label: {
                Text("+ Add a note")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color(red: 138/255, green: 138/255, blue: 143/255))
            }
            .buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                sectionLabel("Note")
                boxTextEditor(
                    text: Binding(
                        get: { asset.notes },
                        set: { asset.notes = $0 }
                    ),
                    placeholder: "Write a note…",
                    minHeight: 56
                )
            }
            .padding(.leading, -4)
        }
    }

    // MARK: - Thumbnail

    private func thumbnailSection(for asset: AssetItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            if asset.assetType == .codeSnippet || asset.assetType == .mcpServer || asset.assetType == .skill {
                codeSnippetThumbnail(for: asset)
            } else if asset.assetType == .webLink && asset.relativeFilePath.isEmpty {
                webLinkThumbnail(for: asset)
            } else {
                // Fixed-height preview, cropped from the upper part like the design.
                Color.clear
                    .overlay(alignment: .top) {
                        CachedImageView(relativePath: asset.relativeFilePath, maxSize: 800, contentMode: .fill)
                    }
                    .clipped()
            }

            // Format badge
            Text(asset.fileFormat)
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 196)
        .clipShape(shape)
        .overlay(shape.strokeBorder(MagpieTheme.fg(0.1), lineWidth: 0.5))
    }

    // MARK: - Color Palette Section

    private func colorPaletteSection(for asset: AssetItem) -> some View {
        VStack(spacing: 8) {
            if isLoadingColors {
                ProgressView()
                    .controlSize(.mini)
                    .frame(height: 32)
            } else if dominantColors.isEmpty {
                Text("No colors extracted")
                    .font(.system(size: 11))
                    .foregroundStyle(InspectorColors.tertiaryText)
                    .italic()
                    .frame(height: 32)
            } else {
                HStack(spacing: 8) {
                    ForEach(0..<dominantColors.count, id: \.self) { index in
                        if index < dominantColors.count && index < colorHexes.count {
                            let color = dominantColors[index]
                            let hex = colorHexes[index]
                            
                            ColorCircle(color: color, hex: hex) {
                                copyToClipboard(hex)
                                copiedHex = hex
                                withAnimation(MagpieTheme.uiMotion) {
                                    showCopiedToast = true
                                }
                                // Reset toast after 1.5 seconds
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    if copiedHex == hex {
                                        withAnimation {
                                            showCopiedToast = false
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(height: 32)
            }
            
            if showCopiedToast {
                Text("Copied \(copiedHex)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(InspectorColors.accentTeal)
                    .transition(.opacity.combined(with: .scale))
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - Dark-Themed Components

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(InspectorColors.labelText)
            .textCase(.uppercase)
            .tracking(0.66)
            .padding(.leading, 2)
            .padding(.bottom, 7)
    }

    /// 38 pt capsule field, optionally with a leading icon (URL).
    private func pillTextField(text: Binding<String>, placeholder: String, icon: String? = nil) -> some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 110/255, green: 110/255, blue: 115/255))
            }
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(InspectorColors.primaryText)
                .inspectorPlaceholder(placeholder, when: text.wrappedValue.isEmpty, size: 13.5)
        }
        .padding(.horizontal, 15)
        .frame(height: 38)
        .background(Capsule().fill(InspectorColors.pillFill))
        .overlay(Capsule().strokeBorder(InspectorColors.pillStroke, lineWidth: 0.5))
    }

    /// Rounded text box with a placeholder (prompt, note).
    private func boxTextEditor(text: Binding<String>, placeholder: String, minHeight: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack(alignment: .topLeading) {
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(InspectorColors.placeholder)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
            TextEditor(text: text)
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(InspectorColors.primaryText)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.hidden)
                // TextEditor has ~5 pt of its own inset; together = 14 / 12.
                .padding(.horizontal, 9)
                .padding(.vertical, 12)
        }
        .frame(minHeight: minHeight, maxHeight: minHeight + 80)
        .background(shape.fill(InspectorColors.pillFill))
        .overlay(shape.strokeBorder(InspectorColors.pillStroke, lineWidth: 0.5))
    }

    // MARK: - Helpers

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func loadDominantColors(for asset: AssetItem) {
        if let hexes = asset.dominantColorsHex, !hexes.isEmpty {
            self.colorHexes = hexes
            self.dominantColors = hexes.compactMap { hexString -> Color? in
                let hex = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                var int: UInt64 = 0
                Scanner(string: hex).scanHexInt64(&int)
                let r, g, b: UInt64
                if hex.count == 6 {
                    (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
                } else {
                    (r, g, b) = (255, 255, 255)
                }
                return Color(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0)
            }
            self.isLoadingColors = false
            return
        }

        dominantColors = []
        colorHexes = []
        isLoadingColors = true
        
        let assetID = asset.id
        let path = asset.relativeFilePath
        
        Task {
            // Use a small thumbnail for color extraction — no need for full image
            let nsImage = await ImageCache.shared.thumbnail(for: path, maxSize: 200)
            
            guard let nsImage, self.asset?.id == assetID else {
                self.isLoadingColors = false
                return
            }
            
            let nsColors = DominantColorExtractor.extractColors(from: nsImage, count: 8)
            let hexes = nsColors.map { color -> String in
                guard let rgbColor = color.usingColorSpace(.deviceRGB) else { return "#FFFFFF" }
                let r = Int(rgbColor.redComponent * 255)
                let g = Int(rgbColor.greenComponent * 255)
                let b = Int(rgbColor.blueComponent * 255)
                return String(format: "#%02X%02X%02X", r, g, b)
            }
            let colors = nsColors.map { Color(nsColor: $0) }
            
            if self.asset?.id == assetID {
                self.dominantColors = colors
                self.colorHexes = hexes
                self.asset?.dominantColorsHex = hexes
                self.isLoadingColors = false
            }
        }
    }

    private func webLinkThumbnail(for asset: AssetItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "globe")
                    .font(.system(size: 16))
                    .foregroundStyle(InspectorColors.accentTeal)
                
                Text(URL(string: asset.sourceURL)?.host ?? "Web Link")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(InspectorColors.secondaryText)
                    .lineLimit(1)
            }
            .padding(.top, 4)
            
            Text(asset.title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(InspectorColors.primaryText)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            
            if !asset.notes.isEmpty {
                Text(asset.notes)
                    .font(.system(size: 11))
                    .foregroundStyle(InspectorColors.secondaryText)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(InspectorColors.pillFill)
    }

    private func codeSnippetThumbnail(for asset: AssetItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Circle().fill(Color.red.opacity(0.7)).frame(width: 6, height: 6)
                Circle().fill(Color.yellow.opacity(0.7)).frame(width: 6, height: 6)
                Circle().fill(Color.green.opacity(0.7)).frame(width: 6, height: 6)
                
                Spacer()
                
                Text(asset.codeLanguage ?? "Code")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(InspectorColors.secondaryText)
            }
            .padding(.bottom, 2)
            
            Text(asset.codeContent ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(InspectorColors.primaryText.opacity(0.85))
                .lineLimit(6)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(height: 140)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(MagpieTheme.adaptive(light: Color(white: 0.97), dark: Color(red: 0.08, green: 0.10, blue: 0.12)))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(InspectorColors.fieldBorder)
                )
        )
    }
}

// MARK: - Chip Assign Section (Collections / Spaces)

/// Renders a single-value assignment (collection or space) as a removable chip,
/// with an inline "+ Add" field — visual match for GatherOS chips.
struct ChipAssignSection: View {
    let icon: String
    let title: String
    @Binding var values: [String]
    var options: [String] = []

    @State private var showPicker = false
    @State private var newText = ""
    @FocusState private var isNewFieldFocused: Bool

    /// Options not already chosen — what the picker offers.
    private var available: [String] { options.filter { !values.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorSectionLabel(title: title)

            FlowLayout(spacing: 6) {
                ForEach(values, id: \.self) { value in
                    HStack(spacing: 6) {
                        Text(value)
                            .font(.system(size: 12.5))
                        Button {
                            values.removeAll { $0 == value }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(MagpieTheme.fg(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    .inspectorChip()
                }

                // "Add" chip — always present so more collections can be added.
                Text("+ Add")
                    .font(.system(size: 12.5))
                    .inspectorChip(style: .add)
                    .contentShape(Capsule())
                    .onTapGesture { showPicker = true }
                .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                    collectionPickerPopover
                }
            }
        }
    }

    private var collectionPickerPopover: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !available.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(available, id: \.self) { name in
                            Button {
                                add(name)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(MagpieTheme.accent)
                                    Text(name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 220)

                Divider()
            }

            // New collection inline
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("New collection…", text: $newText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($isNewFieldFocused)
                    .onSubmit { commitNew() }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 230)
        .onAppear {
            // Focus the text field only when there's nothing to pick from.
            if available.isEmpty {
                DispatchQueue.main.async { isNewFieldFocused = true }
            }
        }
    }

    private func add(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !values.contains(trimmed) else { return }
        values.append(trimmed)
        showPicker = false
    }

    private func commitNew() {
        add(newText)
        newText = ""
    }
}

// MARK: - Tags Section

struct TagsSection: View {
    let asset: AssetItem

    @State private var newTagText = ""
    @State private var isTagging = false
    @FocusState private var isAddingTag: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorSectionLabel(title: "Tags")

            FlowLayout(spacing: 6) {
                ForEach(asset.tags, id: \.self) { tag in
                    HStack(spacing: 6) {
                        Text(tag)
                            .font(.system(size: 12.5))
                        Button {
                            asset.tags.removeAll { $0 == tag }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(MagpieTheme.fg(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    .inspectorChip()
                }

                // Inline add tag field
                HStack(spacing: 4) {
                    if isAddingTag {
                        Text("+")
                            .font(.system(size: 12.5))
                        TextField("", text: $newTagText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(MagpieTheme.fg(1.0))
                            .inspectorPlaceholder("tag", when: newTagText.isEmpty, size: 12.5)
                            .frame(minWidth: 40, maxWidth: 90)
                            .focused($isAddingTag)
                            .onSubmit { commitTag() }
                    } else {
                        Text("+ Add tag")
                            .font(.system(size: 12.5))
                    }
                }
                .inspectorChip(style: .add)
                .contentShape(Capsule())
                .onTapGesture {
                    isAddingTag = true
                }

                // Auto-tag — vision model looks at the image (falls back to
                // deriving tags from title & prompt words if AI isn't available).
                Button {
                    autoTag()
                } label: {
                    HStack(spacing: 5) {
                        if isTagging {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(MagpieTheme.adaptive(light: Color(red: 110/255, green: 80/255, blue: 210/255), dark: Color(red: 201/255, green: 182/255, blue: 255/255)))
                        } else {
                            Text("✦")
                                .font(.system(size: 11))
                        }
                        Text(isTagging ? "Tagging…" : "Auto-tag")
                            .font(.system(size: 12.5))
                    }
                    .inspectorChip(style: .ai)
                }
                .buttonStyle(.microAnimated)
                .disabled(isTagging)
            }
        }
        .onChange(of: isAddingTag) { _, focused in
            if !focused { commitTag() }
        }
    }

    private func autoTag() {
        guard !isTagging else { return }
        // For images, ask a vision model to look at the picture. If no AI provider
        // is connected, or it fails, or the asset isn't an image, fall back to the
        // keyword heuristic so the button always does something useful.
        let isVisual = asset.assetType == .image || asset.assetType == .gif
        let visionOn = UserDefaults.standard.object(forKey: AIFeatures.autoTagKey) as? Bool ?? true
        guard isVisual, visionOn, !asset.relativeFilePath.isEmpty else {
            keywordAutoTag()
            return
        }

        isTagging = true
        let target = asset
        Task {
            do {
                let tags = try await AIClient.suggestTags(for: target)
                for tag in tags where !target.tags.contains(tag) {
                    target.tags.append(tag)
                }
            } catch {
                keywordAutoTag()
            }
            isTagging = false
        }
    }

    /// Offline fallback: derive a few tags from the title and prompt words.
    private func keywordAutoTag() {
        let stopWords: Set<String> = ["the", "and", "with", "for", "from", "this", "that", "into", "are", "was", "has", "have", "modern", "image", "untitled", "copy"]
        let source = "\(asset.title) \(asset.prompt)"
        let words = source
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 3 && !stopWords.contains($0) && Int($0) == nil }

        var added = 0
        for word in words {
            if !asset.tags.contains(word) {
                asset.tags.append(word)
                added += 1
            }
            if added >= 3 { break }
        }
    }

    private func commitTag() {
        let tag = newTagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !tag.isEmpty && !asset.tags.contains(tag) {
            asset.tags.append(tag)
        }
        newTagText = ""
        isAddingTag = false
    }
}

// MARK: - Inspector chips & labels

struct InspectorSectionLabel: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(InspectorColors.labelText)
            .textCase(.uppercase)
            .tracking(0.66)
            .padding(.leading, 2)
    }
}

enum InspectorChipStyle { case value, add, ai }

extension View {
    /// Our own placeholder for plain text fields: the system one follows the
    /// window's appearance; ours uses the inspector's label grey in both themes.
    func inspectorPlaceholder(_ text: String, when isEmpty: Bool, size: CGFloat) -> some View {
        overlay(alignment: .leading) {
            if isEmpty {
                Text(text)
                    .font(.system(size: size))
                    .foregroundStyle(InspectorColors.placeholder)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    /// 28 pt capsule chip: a value, the outlined "+ Add" chip, or the violet AI chip.
    func inspectorChip(style: InspectorChipStyle = .value) -> some View {
        let fg: Color, bg: Color, stroke: Color
        switch style {
        case .value: fg = MagpieTheme.gray(0.87); bg = MagpieTheme.fg(0.08); stroke = .clear
        case .add:   fg = MagpieTheme.gray(0.67); bg = .clear; stroke = MagpieTheme.fg(0.16)
        case .ai:    fg = MagpieTheme.adaptive(light: Color(red: 110/255, green: 80/255, blue: 210/255), dark: Color(red: 201/255, green: 182/255, blue: 255/255))
                     bg = Color(red: 160/255, green: 130/255, blue: 255/255).opacity(0.12); stroke = .clear
        }
        return self
            .foregroundStyle(fg)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(bg))
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
    }
}

// MARK: - Flow Layout (wrapping chips row)

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Color Circle Subview

struct ColorCircle: View {
    let color: Color
    let hex: String
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 24, height: 24)
            .overlay(
                Circle()
                    .stroke(MagpieTheme.fg(0.15), lineWidth: 1)
            )
            .scaleEffect(isHovered ? 1.2 : 1.0)
            .elevation(isHovered ? .low : nil)
            .animation(MagpieTheme.microMotion, value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
            .onTapGesture {
                action()
            }
            .help(hex)
    }
}
