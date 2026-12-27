//
//  InspectorView.swift
//  Magpie
//
//  Everything about the open asset, on the right of the viewer. No panel of its
//  own: its groups are see-through boxes on the viewer's blurred background.
//  (Design: Cape → "Redesign flow" → 11.1, 11.6)
//

import SwiftUI

struct InspectorView: View {
    let asset: AssetItem
    /// "8 of 48"
    let position: String
    /// Off while a window (the settings) lies over the viewer.
    let isActive: Bool
    let variations: VariationMaker
    let onOpen: (AssetItem) -> Void
    /// Gets the point (in the gallery space) its menu opens at.
    let onCollections: (CGPoint) -> Void
    let onClose: () -> Void

    static let width: CGFloat = 272
    static let margin: CGFloat = 20
    /// What it takes from the viewer's width: its margin and a gap to the image.
    static let columnWidth = width + margin + 20

    /// The groups fade out below the header and at the window's bottom edge.
    private static let topFade: CGFloat = 14
    private static let bottomFade: CGFloat = 32

    private static var fades: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: topFade)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottomFade)
        }
    }

    @State private var model = InspectorModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !model.colorHexes.isEmpty { InspectorPalette(hexes: model.colorHexes) }
                    InspectorPrompt(asset: asset, model: model, variations: variations)
                    if asset.isPicture { InspectorVariations(asset: asset, maker: variations, onOpen: onOpen) }
                    belongings
                    file
                }
                // As tall as the fades, so nothing is faded at either end.
                .padding(.top, Self.topFade)
                .padding(.bottom, Self.bottomFade)
                // The focus ring of the prompt.
                .padding(.horizontal, 3)
            }
            .mask { Self.fades }
            .padding(.horizontal, -3)
        }
        .font(.system(size: InspectorStyle.text))
        .foregroundStyle(MagpieTheme.floatingInk)
        .frame(width: Self.width)
        .onChange(of: asset, initial: true) { _, asset in model.load(asset) }
        // The settings may have been where a provider was connected.
        .onChange(of: isActive, initial: true) { _, isActive in if isActive { model.refreshProviders() } }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                InlineEditableText(
                    text: Binding(get: { asset.title }, set: { asset.title = $0 }),
                    placeholder: "Untitled", size: 15, weight: .semibold, axis: .vertical, maxLines: 3
                )
                Text(position)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(InspectorStyle.muted)
            }
            Button(action: onClose) {
                MenuGlyph(icon: .close, size: 11)
                    .foregroundStyle(InspectorStyle.muted)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.microAnimated)
            .focusable(false)
            .help("Hide inspector")
            .accessibilityLabel("Hide inspector")
            .padding(.trailing, -4)
        }
    }

    // MARK: - Facts

    /// Where it belongs.
    private var belongings: some View {
        VStack(spacing: 0) {
            InspectorRow("Collections", isFirst: true) { collections }
            InspectorRow("Tags", action: tagAction) {
                InspectorTags(asset: asset)
            }
            InspectorRow("Source") {
                HStack(spacing: 6) {
                    InlineEditableText(
                        text: Binding(get: { asset.sourceURL }, set: { asset.sourceURL = $0 }),
                        placeholder: "Add a link", isValue: true,
                        display: { URL(string: $0)?.host() ?? $0 }
                    )
                    if let url = sourceLink {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(InspectorStyle.muted)
                                .contentShape(Rectangle().inset(by: -6))
                        }
                        .buttonStyle(.microAnimated)
                        .focusable(false)
                        .help("Open the link")
                        .accessibilityLabel("Open the link")
                    }
                }
            }
            InspectorRow("Note") {
                InlineEditableText(
                    text: Binding(get: { asset.notes }, set: { asset.notes = $0 }),
                    placeholder: "Add a note", isValue: true, axis: .vertical, maxLines: 8
                )
            }
        }
        .inspectorBox()
    }

    private var file: some View {
        VStack(spacing: 0) {
            InspectorRow("Kind", isFirst: true) { Text(asset.kindName) }
            if asset.imageWidth > 0, asset.imageHeight > 0 {
                InspectorRow("Dimensions") { Text(verbatim: "\(Int(asset.imageWidth)) × \(Int(asset.imageHeight))") }
            }
            if let size = model.fileSize { InspectorRow("Size") { Text(size) } }
            InspectorRow("Saved") { Text(savedDate) }
        }
        .monospacedDigit()
        .inspectorBox()
    }

    private var collections: some View {
        CollectionsButton(names: asset.collectionNames, onOpen: onCollections)
    }

    private var tagAction: InspectorRowAction? {
        InspectorRowAction(title: model.isTagging ? "Tagging…" : "Suggest", isAlwaysShown: asset.tags.isEmpty || model.isTagging) {
            model.suggestTags()
        }
    }

    private var sourceLink: URL? {
        guard let url = URL(string: asset.sourceURL), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    private var savedDate: String {
        if Calendar.current.isDateInToday(asset.dateAdded) { return "Today" }
        if Calendar.current.isDateInYesterday(asset.dateAdded) { return "Yesterday" }
        let day = Date.FormatStyle.dateTime.day().month(.wide)
        let isThisYear = Calendar.current.isDate(asset.dateAdded, equalTo: .now, toGranularity: .year)
        return asset.dateAdded.formatted(isThisYear ? day : day.year())
    }
}

// MARK: - Style

enum InspectorStyle {
    /// Stronger than the page's grey: it stands on the image's colors.
    static let muted = MagpieTheme.fg(0.68)
    /// The size of the system's own inspectors.
    static let text: CGFloat = 12
    /// A group: the image's colors show through it.
    static let box = MagpieTheme.adaptive(light: Color.white.opacity(0.52), dark: Color.white.opacity(0.08))
}

extension View {
    /// One group of the inspector. `isFocused`: its text is being edited.
    func inspectorBox(isFocused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(isFocused ? MagpieTheme.floating : InspectorStyle.box)
                if isFocused {
                    shape.strokeBorder(MagpieTheme.selection, lineWidth: 1)
                    shape.inset(by: -1.5).stroke(MagpieTheme.selection.opacity(0.35), lineWidth: 3)
                }
            }
    }
}

// MARK: - Palette

/// The image's colors as one unbroken strip; a click copies the hex.
private struct InspectorPalette: View {
    let hexes: [String]

    @State private var copied: String?

    private static let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(hexes.prefix(InspectorModel.colorCount).enumerated()), id: \.offset) { _, hex in
                Button { copy(hex) } label: {
                    Rectangle()
                        .fill(Color(hex: hex))
                        .frame(height: 24)
                        .overlay {
                            if copied == hex {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.5), radius: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.microAnimated)
                .focusable(false)
                .help("Copy \(hex)")
                .accessibilityLabel("Copy \(hex)")
            }
        }
        .clipShape(Self.shape)
        .overlay { Self.shape.strokeBorder(MagpieTheme.fg(0.12), lineWidth: 0.5) }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { copied = nil }
        }
    }

    private func copy(_ hex: String) {
        NSPasteboard.general.setText(hex)
        copied = hex
    }
}

// MARK: - Buttons

/// A word at the end of a group's title that does something.
struct InspectorTextButton: View {
    let title: String
    var isQuiet = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.medium)
                .foregroundStyle(isQuiet != isHovered ? InspectorStyle.muted : MagpieTheme.floatingInk)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Rows

private struct InspectorRowAction {
    let title: String
    /// Otherwise only under the pointer.
    var isAlwaysShown = false
    let run: () -> Void
}

/// A label with its value at the other end, a hairline above.
private struct InspectorRow<Value: View>: View {
    let label: String
    let isFirst: Bool
    let action: InspectorRowAction?
    let value: Value

    @State private var isHovered = false

    init(_ label: String, isFirst: Bool = false, action: InspectorRowAction? = nil, @ViewBuilder value: () -> Value) {
        self.label = label
        self.isFirst = isFirst
        self.action = action
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).fixedSize()
            if let action {
                // Keeps its place while hidden: when it came and went under the
                // pointer, the value wrapped anew and all below it jumped
                // during a scroll.
                let isShown = isHovered || action.isAlwaysShown
                InspectorTextButton(title: action.title, isQuiet: true, action: action.run)
                    .fixedSize()
                    .opacity(isShown ? 1 : 0)
                    .allowsHitTesting(isShown)
            }
            value
                .foregroundStyle(InspectorStyle.muted)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle().fill(MagpieTheme.floatingDivider).frame(height: 0.5)
            }
        }
        .contentShape(Rectangle())
        // Rows slide under the pointer while scrolling: only the one that shows
        // something for it is drawn again.
        .onHover { if action != nil { isHovered = $0 } }
    }
}

/// The names, one under the other; a click opens the menu to change them.
private struct CollectionsButton: View {
    let names: [String]
    let onOpen: (CGPoint) -> Void

    /// Not observed: it changes in every frame of a scroll.
    private final class Place {
        var frame: CGRect = .zero
    }
    @State private var place = Place()

    var body: some View {
        Button { onOpen(CGPoint(x: place.frame.minX, y: place.frame.maxY + 6)) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .trailing, spacing: 2) {
                    if names.isEmpty { Text("Add to a collection") }
                    ForEach(names, id: \.self) { Text($0).lineLimit(1) }
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Change collections")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("gallerySpace")) } action: { place.frame = $0 }
    }
}

/// Tags as one line of text: "ocean, aerial".
private struct InspectorTags: View {
    let asset: AssetItem

    /// What is being typed; becomes tags when the field is left.
    @State private var draft: String?

    var body: some View {
        InlineEditableText(
            text: Binding(get: { draft ?? asset.tags.joined(separator: ", ") }, set: { draft = $0 }),
            placeholder: "Add tags", isValue: true, axis: .vertical, maxLines: 6, onEnd: commit
        )
        .onChange(of: asset.id) { _, _ in draft = nil }
    }

    private func commit() {
        guard let draft else { return }
        var tags: [String] = []
        for part in draft.split(separator: ",") {
            let tag = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !tag.isEmpty, !tags.contains(tag) { tags.append(tag) }
        }
        asset.tags = tags
        self.draft = nil
    }
}

// MARK: - Inline editable text

/// Plain text that turns into a field when clicked (Return or clicking away
/// ends editing) and looks the same either way. The AppKit field only exists
/// while editing, so opening the viewer and paging don't pay for it.
private struct InlineEditableText: View {
    @Binding var text: String
    let placeholder: String
    /// The value of a row: grey, at its end.
    var isValue = false
    var size: CGFloat = InspectorStyle.text
    var weight: Font.Weight = .regular
    var axis: Axis = .horizontal
    var maxLines = 1
    var onEnd: () -> Void = {}
    /// How the value reads while it isn't edited.
    var display: (String) -> String = { $0 }

    @State private var isEditing = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if isEditing {
                TextField("", text: $text, axis: axis)
                    .textFieldStyle(.plain)
                    .foregroundStyle(MagpieTheme.floatingInk)
                    .lineLimit(1...maxLines)
                    .focused($isFocused)
                    .onSubmit { isFocused = false }
                    .onAppear { isFocused = true }
                    .onChange(of: isFocused) { _, focused in
                        if !focused { end() }
                    }
            } else {
                Text(text.isEmpty ? placeholder : display(text))
                    .foregroundStyle(text.isEmpty || isValue ? InspectorStyle.muted : MagpieTheme.floatingInk)
                    .lineLimit(maxLines)
                    .frame(maxWidth: .infinity, alignment: isValue ? .trailing : .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { isEditing = true }
            }
        }
        .font(.system(size: size, weight: weight))
    }

    private func end() {
        isEditing = false
        onEnd()
    }
}

private extension AssetItem {
    /// "WebP image", as Finder says it.
    var kindName: String {
        switch assetType {
        case .webLink: "Web link"
        case .codeSnippet: "Code"
        case .mcpServer: "MCP server"
        case .skill: "Skill"
        case .image, .gif: "\(fileFormat == "WEBP" ? "WebP" : fileFormat) image"
        case .video: "\(fileFormat) video"
        }
    }
}
