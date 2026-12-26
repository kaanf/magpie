//
//  InspectorView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData
import AppKit

// MARK: - Colors

enum InspectorColors {
    static let primaryText = MagpieTheme.fg(0.92)
    static let tertiaryText = MagpieTheme.fg(0.38)
    /// Section and row labels (#6F6F75).
    static let label = MagpieTheme.adaptive(light: Color(red: 111/255, green: 111/255, blue: 117/255), dark: Color(white: 0.6))
    /// Meta line under the title (#7D7D82).
    static let meta = MagpieTheme.adaptive(light: Color(red: 125/255, green: 125/255, blue: 130/255), dark: Color(white: 0.55))
    /// Placeholder text in every inspector field.
    static let placeholder = MagpieTheme.adaptive(light: Color(red: 166/255, green: 166/255, blue: 171/255), dark: Color(white: 0.42))
    /// Grouped key–value box.
    static let box = MagpieTheme.adaptive(light: .white, dark: Color(white: 0.19))
    static let boxStroke = MagpieTheme.adaptive(light: Color.black.opacity(0.14), dark: Color.white.opacity(0.08))
    static let rowDivider = MagpieTheme.fg(0.07)
}

/// Aqua gel capsule used for every primary action (see `AquaGel`).
struct AccentGlassCapsule: View {
    var body: some View {
        AquaGel(shape: Capsule())
    }
}

/// Section separator: a hairline with a light line under it (etched).
private struct InspectorDivider: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(MagpieTheme.adaptive(light: Color.black.opacity(0.09), dark: Color.black.opacity(0.45))).frame(height: 1)
            Rectangle().fill(MagpieTheme.adaptive(light: Color.white, dark: Color.white.opacity(0.04))).frame(height: 1)
        }
        .allowsHitTesting(false)
    }
}

/// The asset viewer's inspector (design: Cape → "Golden Gate × Aqua" → 05):
/// a flat panel docked to the window's right edge. Title + meta + palette,
/// a Source / Note box, the prompt, collections, tags, and the actions pinned
/// to the bottom (Copy prompt + the blue "Generate variation").
struct InspectorView: View {
    @Binding var asset: AssetItem?

    static let width: CGFloat = 348

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \AssetCollection.dateAdded, order: .reverse) private var savedCollections: [AssetCollection]

    private var collectionNames: [String] { savedCollections.map(\.name) }

    @State private var dominantColors: [Color] = []
    @State private var colorHexes: [String] = []
    @State private var isLoadingColors = false
    @State private var selectedColorIndex = 0
    @State private var copiedHex = false
    @State private var fileSizeText: String? = nil
    @State private var isGenerating = false
    @State private var genMessage: String? = nil
    @State private var isDescribing = false
    @State private var describeMessage: String? = nil
    @FocusState private var promptFocused: Bool
    @State private var editingPrompt = false

    var body: some View {
        Group {
            if let asset = asset {
                inspectorContent(for: asset)
            } else {
                emptyState
            }
        }
        // Width, material and divider come from the pane that hosts it
        // (`AssetDetailView.inspectorPane`, Golden Gate adjacent inspector).
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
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
                .foregroundStyle(InspectorColors.label)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Content

    private func inspectorContent(for asset: AssetItem) -> some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    headerSection(for: asset)
                    InspectorDivider()
                    detailsSection(for: asset)
                    InspectorDivider()
                    promptSection(for: asset)
                    InspectorDivider()
                    ChipAssignSection(
                        icon: "folder",
                        title: "Collections",
                        values: Binding(
                            get: { asset.collectionNames },
                            set: { asset.setCollections($0) }
                        ),
                        options: collectionNames
                    )
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    InspectorDivider()
                    TagsSection(asset: asset)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                }
            }
            footer(for: asset)
        }
        .onAppear { load(asset) }
        .onChange(of: self.asset) { _, newValue in
            describeMessage = nil
            genMessage = nil
            if let newValue {
                load(newValue)
            } else {
                dominantColors = []
                colorHexes = []
                fileSizeText = nil
            }
        }
    }

    private func load(_ asset: AssetItem) {
        selectedColorIndex = 0
        copiedHex = false
        loadDominantColors(for: asset)
        loadFileSize(for: asset)
    }

    // MARK: - Header (title, meta, palette)

    private func headerSection(for asset: AssetItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            InlineEditableText(
                text: Binding(get: { asset.title }, set: { asset.title = $0 }),
                placeholder: "Untitled",
                size: 17, weight: .bold, axis: .vertical, maxLines: 3
            )

            Text(metaLine(for: asset))
                .font(.system(size: 11.5))
                .foregroundStyle(InspectorColors.meta)
                .monospacedDigit()
                .lineLimit(2)
                .padding(.top, 3)

            paletteRow
                .padding(.top, 14)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    /// "PNG · 2400 × 1600 · 1.2 MB · Added Dec 21"
    private func metaLine(for asset: AssetItem) -> String {
        var parts = [asset.fileFormat]
        if asset.imageWidth > 0, asset.imageHeight > 0 {
            parts.append("\(Int(asset.imageWidth)) × \(Int(asset.imageHeight))")
        }
        if let fileSizeText { parts.append(fileSizeText) }
        let sameYear = Calendar.current.isDate(asset.dateAdded, equalTo: .now, toGranularity: .year)
        let date = sameYear
            ? asset.dateAdded.formatted(.dateTime.month(.abbreviated).day())
            : asset.dateAdded.formatted(.dateTime.month(.abbreviated).day().year())
        parts.append("Added \(date)")
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var paletteRow: some View {
        HStack(spacing: 7) {
            if isLoadingColors {
                ProgressView().controlSize(.mini)
            } else if colorHexes.isEmpty {
                Text("No colors extracted")
                    .font(.system(size: 11.5))
                    .foregroundStyle(InspectorColors.meta)
            } else {
                let count = min(8, dominantColors.count, colorHexes.count)
                ForEach(0..<count, id: \.self) { i in
                    Button {
                        selectedColorIndex = i
                        copyHex(colorHexes[i])
                    } label: {
                        AquaBead(color: dominantColors[i], size: 20)
                            .overlay {
                                if i == selectedColorIndex {
                                    Circle().inset(by: -3).stroke(MagpieTheme.fg(0.55), lineWidth: 2)
                                }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.microAnimated)
                    .focusable(false)
                    .help("Copy \(colorHexes[i])")
                }
            }
            Spacer(minLength: 6)
            if colorHexes.indices.contains(selectedColorIndex) {
                let hex = colorHexes[selectedColorIndex]
                Button { copyHex(hex) } label: {
                    Text(copiedHex ? "Copied" : hex)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(InspectorColors.primaryText)
                        .padding(.horizontal, 9)
                        .frame(width: 82, height: 24, alignment: .leading)
                        .aquaField(cornerRadius: 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Copy hex")
            }
        }
        .frame(height: 28)
        .animation(MagpieTheme.microMotion, value: selectedColorIndex)
    }

    private func copyHex(_ hex: String) {
        copyToClipboard(hex)
        copiedHex = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedHex = false }
    }

    // MARK: - Details box (Source / Note)

    private func detailsSection(for asset: AssetItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(spacing: 0) {
            detailRow("Source") {
                InlineEditableText(
                    text: Binding(get: { asset.sourceURL }, set: { asset.sourceURL = $0 }),
                    placeholder: "Add a link",
                    size: 12.5
                )
                if let url = URL(string: asset.sourceURL), url.scheme?.hasPrefix("http") == true {
                    Button { NSWorkspace.shared.open(url) } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(InspectorColors.label)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.microAnimated)
                    .help("Open in browser")
                }
            }
            Rectangle().fill(InspectorColors.rowDivider).frame(height: 1)
            detailRow("Note") {
                InlineEditableText(
                    text: Binding(get: { asset.notes }, set: { asset.notes = $0 }),
                    placeholder: "Add a note",
                    size: 12.5, axis: .vertical, maxLines: 8
                )
            }
        }
        .background(shape.fill(InspectorColors.box))
        .overlay(shape.strokeBorder(InspectorColors.boxStroke, lineWidth: 0.5))
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    private func detailRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(InspectorColors.label)
                .frame(width: 64, alignment: .leading)
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 36)
    }

    // MARK: - Prompt

    private var promptPlaceholder: some View {
        Text("No prompt yet. Write one, or let AI describe the image.")
            .font(.system(size: 12.5))
            .lineSpacing(2.5)
            .foregroundStyle(InspectorColors.placeholder)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .allowsHitTesting(false)
    }

    private func promptSection(for asset: AssetItem) -> some View {
        let isVisual = asset.assetType == .image || asset.assetType == .gif
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                InspectorSectionLabel(title: isVisual ? "Image prompt" : "Prompt")
                Spacer()
                iconButton("doc.on.doc", help: "Copy prompt", enabled: !asset.prompt.isEmpty) {
                    copyToClipboard(asset.prompt)
                }
                iconButton("arrow.clockwise", help: "Let AI write a prompt for this image",
                           enabled: !isDescribing && !asset.relativeFilePath.isEmpty,
                           busy: isDescribing) {
                    describePrompt()
                }
            }
            .padding(.bottom, 9)

            ZStack(alignment: .topLeading) {
                if editingPrompt {
                    if asset.prompt.isEmpty {
                        promptPlaceholder
                    }
                    TextEditor(text: Binding(get: { asset.prompt }, set: { asset.prompt = $0 }))
                        .font(.system(size: 12.5))
                        .lineSpacing(2.5)
                        .foregroundStyle(InspectorColors.primaryText)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.hidden)
                        .focused($promptFocused)
                        // TextEditor has ~5 pt of its own inset; together = 12 / 10.
                        .padding(.horizontal, 7)
                        .padding(.vertical, 10)
                        .onAppear { promptFocused = true }
                } else {
                    // Plain SwiftUI text until clicked: an NSTextView costs a
                    // CPU glyph render on every open and every page (measured).
                    Group {
                        if asset.prompt.isEmpty {
                            promptPlaceholder
                        } else {
                            Text(asset.prompt)
                                .font(.system(size: 12.5))
                                .lineSpacing(2.5)
                                .foregroundStyle(InspectorColors.primaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture { editingPrompt = true }
                }
            }
            .onChange(of: promptFocused) { _, focused in
                if !focused { editingPrompt = false }
            }
            .frame(minHeight: 76, maxHeight: 180)
            .fixedSize(horizontal: false, vertical: true)
            .aquaField(focused: promptFocused, cornerRadius: 8)

            if let describeMessage {
                Text(describeMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(InspectorColors.meta)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    private func iconButton(_ icon: String, help: String, enabled: Bool = true, busy: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: icon).font(.system(size: 11.5, weight: .medium))
                }
            }
            .foregroundStyle(InspectorColors.label)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.microAnimated)
        .disabled(!enabled)
        .opacity(enabled || busy ? 1 : 0.4)
        .help(help)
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

    // MARK: - Footer actions

    private enum PrimaryAction { case variation, visitSite }

    private func primaryAction(for asset: AssetItem) -> PrimaryAction? {
        if asset.assetType == .webLink { return .visitSite }
        if asset.assetType == .image || asset.assetType == .gif,
           UserDefaults.standard.object(forKey: AIFeatures.variationKey) as? Bool ?? true {
            return .variation
        }
        return nil
    }

    private func footer(for asset: AssetItem) -> some View {
        let primary = primaryAction(for: asset)
        return VStack(spacing: 8) {
            if let genMessage {
                Text(genMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(InspectorColors.meta)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            HStack(spacing: 8) {
                Button { copyToClipboard(asset.prompt) } label: {
                    Text("Copy prompt")
                        .font(.system(size: 13, weight: .semibold))
                        .aquaSecondaryInk()
                        .padding(.horizontal, 18)
                        .frame(maxWidth: primary == nil ? .infinity : nil)
                        .frame(height: 30)
                        .background(AquaSecondaryCapsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.microAnimated)
                .disabled(asset.prompt.isEmpty)
                .opacity(asset.prompt.isEmpty ? 0.5 : 1)

                switch primary {
                case .variation:
                    gelButton(icon: isGenerating ? nil : "sparkle",
                              title: isGenerating ? "Generating…" : "Generate variation",
                              busy: isGenerating,
                              help: "Generates a new image variation with your default AI provider") {
                        generateVariation()
                    }
                    .disabled(isGenerating)
                case .visitSite:
                    gelButton(icon: "safari", title: "Visit site", help: "Open this website in your default browser") {
                        if let url = URL(string: asset.sourceURL), !asset.sourceURL.isEmpty {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .disabled(asset.sourceURL.isEmpty)
                    .opacity(asset.sourceURL.isEmpty ? 0.5 : 1)
                case nil:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .overlay(alignment: .top) { InspectorDivider() }
    }

    private func gelButton(icon: String?, title: String, busy: Bool = false, help: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.mini).tint(MagpieTheme.accentGlassInk)
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 11, weight: .bold))
                }
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(MagpieTheme.accentGlassInk)
            .aquaInk()
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(AccentGlassCapsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
        .help(help)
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

    // MARK: - Helpers

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func loadFileSize(for asset: AssetItem) {
        fileSizeText = nil
        guard !asset.relativeFilePath.isEmpty else { return }
        let url = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
        let assetID = asset.id
        Task {
            let bytes = await Task.detached(priority: .utility) { () -> Int64? in
                (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
            }.value
            guard let bytes, self.asset?.id == assetID else { return }
            fileSizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    private func loadDominantColors(for asset: AssetItem) {
        if let hexes = asset.dominantColorsHex, !hexes.isEmpty {
            self.colorHexes = hexes
            self.dominantColors = hexes.map(Self.color(fromHex:))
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

            guard let cg = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                self.isLoadingColors = false
                return
            }
            let hexes = await Task.detached(priority: .userInitiated) {
                DominantColorExtractor.extractHexes(from: cg, count: 8)
            }.value

            if self.asset?.id == assetID {
                self.dominantColors = hexes.map(Self.color(fromHex:))
                self.colorHexes = hexes
                self.asset?.dominantColorsHex = hexes
                self.isLoadingColors = false
            }
        }
    }

    private static func color(fromHex hexString: String) -> Color {
        let hex = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        guard hex.count == 6 else { return .white }
        return Color(red: Double(int >> 16) / 255, green: Double(int >> 8 & 0xFF) / 255, blue: Double(int & 0xFF) / 255)
    }
}

// MARK: - Chip Assign Section (Collections)

/// Removable chips for the asset's collections, plus a "+ Add" chip that opens
/// a picker (existing collections or a new name).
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
        VStack(alignment: .leading, spacing: 9) {
            InspectorSectionLabel(title: title)

            FlowLayout(spacing: 6) {
                ForEach(values, id: \.self) { value in
                    InspectorChip(title: value) {
                        values.removeAll { $0 == value }
                    }
                }

                // "Add" chip — always present so more collections can be added.
                InspectorAddChip(title: "+ Add")
                    .onTapGesture { showPicker = true }
                    .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                        collectionPickerPopover
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                InspectorSectionLabel(title: "Tags")
                Spacer()
                // Auto-tag — vision model looks at the image (falls back to
                // deriving tags from title & prompt words if AI isn't available).
                Button {
                    autoTag()
                } label: {
                    HStack(spacing: 5) {
                        if isTagging {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkle").font(.system(size: 9.5, weight: .bold))
                        }
                        Text(isTagging ? "Tagging…" : "Auto-tag")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .aquaSecondaryInk()
                    .padding(.horizontal, 11)
                    .frame(height: 22)
                    .background(AquaSecondaryCapsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.microAnimated)
                .disabled(isTagging)
                .help("Suggest tags for this asset")
            }

            FlowLayout(spacing: 6) {
                ForEach(asset.tags, id: \.self) { tag in
                    InspectorChip(title: tag) {
                        asset.tags.removeAll { $0 == tag }
                    }
                }

                // Inline add tag field
                Group {
                    if isAddingTag {
                        HStack(spacing: 3) {
                            Text("+")
                            TextField("", text: $newTagText)
                                .textFieldStyle(.plain)
                                .foregroundStyle(MagpieTheme.fg(0.9))
                                .inspectorPlaceholder("tag", when: newTagText.isEmpty, size: 11.5)
                                .frame(minWidth: 40, maxWidth: 90)
                                .focused($isAddingTag)
                                .onSubmit { commitTag() }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(InspectorColors.label)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .overlay(Capsule().strokeBorder(MagpieTheme.fg(0.2), lineWidth: 0.5))
                    } else {
                        InspectorAddChip(title: "+ Add tag")
                    }
                }
                .contentShape(Capsule())
                .onTapGesture { isAddingTag = true }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

// MARK: - Inline editable text

/// Shows plain SwiftUI text and turns into a text field when clicked
/// (Return or clicking away ends editing). Looks the same either way; the
/// AppKit field only exists while editing, so opening the viewer and paging
/// through assets don't pay for creating and drawing native text fields.
struct InlineEditableText: View {
    @Binding var text: String
    let placeholder: String
    var size: CGFloat = 12.5
    var weight: Font.Weight = .regular
    var axis: Axis = .horizontal
    var maxLines: Int = 1

    @State private var editing = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                TextField("", text: $text, axis: axis)
                    .textFieldStyle(.plain)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(InspectorColors.primaryText)
                    .lineLimit(1...maxLines)
                    .inspectorPlaceholder(placeholder, when: text.isEmpty, size: size, weight: weight)
                    .focused($focused)
                    .onSubmit { focused = false }
                    .onAppear { focused = true }
                    .onChange(of: focused) { _, isFocused in
                        if !isFocused { editing = false }
                    }
            } else {
                Text(text.isEmpty ? placeholder : text)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(text.isEmpty ? InspectorColors.placeholder : InspectorColors.primaryText)
                    .lineLimit(maxLines)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = true }
            }
        }
    }
}

// MARK: - Inspector chips & labels

struct InspectorSectionLabel: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(InspectorColors.label)
    }
}

/// A value chip: small Aqua lens capsule with a grey round × to remove it.
struct InspectorChip: View {
    let title: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .aquaSecondaryInk()
                .lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 6.5, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 14, height: 14)
                    .background(
                        Circle().fill(LinearGradient(
                            colors: [Color(red: 169/255, green: 169/255, blue: 173/255), Color(red: 138/255, green: 138/255, blue: 143/255)],
                            startPoint: .top, endPoint: .bottom
                        ))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Remove")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 22)
        .background(AquaSecondaryCapsule())
    }
}

/// The outlined "+ Add" chip.
struct InspectorAddChip: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(InspectorColors.label)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .overlay(Capsule().strokeBorder(MagpieTheme.fg(0.2), lineWidth: 0.5))
            .contentShape(Capsule())
    }
}

extension View {
    /// Our own placeholder for plain text fields: the system one follows the
    /// window's appearance; ours uses the inspector's placeholder grey in both themes.
    func inspectorPlaceholder(_ text: String, when isEmpty: Bool, size: CGFloat,
                              weight: Font.Weight = .regular) -> some View {
        overlay(alignment: .topLeading) {
            if isEmpty {
                Text(text)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(InspectorColors.placeholder)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
        }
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

