//
//  InspectorView.swift
//  Magpie
//
//  Everything about the open asset, on the right of the viewer. No panel of its
//  own: the text stands on the viewer's blurred background.
//  (Design: Cape → "Redesign flow" → 2.1)
//

import SwiftUI
import SwiftData

struct InspectorView: View {
    let asset: AssetItem
    /// "8 of 48"
    let position: String
    /// Gets the point (in the gallery space) its menu opens at.
    let onCollections: (CGPoint) -> Void
    let onClose: () -> Void

    static let width: CGFloat = 236
    static let margin: CGFloat = 24
    /// What it takes from the viewer's width: its margin and a gap to the image.
    static let columnWidth = width + margin + 24

    @Environment(\.modelContext) private var modelContext
    @State private var model = InspectorModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !model.colorHexes.isEmpty { InspectorPalette(hexes: model.colorHexes) }
                    InspectorPrompt(asset: asset, model: model)
                    Rectangle()
                        .fill(MagpieTheme.fg(0.12))
                        .frame(height: 1)
                    facts
                }
                .padding(.vertical, 14)
            }
            footer
        }
        .font(.system(size: InspectorStyle.text))
        .foregroundStyle(MagpieTheme.floatingInk)
        .frame(width: Self.width)
        .onChange(of: asset, initial: true) { _, asset in model.load(asset) }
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

    private var facts: some View {
        VStack(alignment: .leading, spacing: 7) {
            InspectorRow("Collections") { collections }
            InspectorRow("Tags", action: tagAction) {
                InspectorTags(asset: asset)
            }
            InspectorRow("Source", action: sourceAction) {
                InlineEditableText(
                    text: Binding(get: { asset.sourceURL }, set: { asset.sourceURL = $0 }),
                    placeholder: "Add a link",
                    display: { URL(string: $0)?.host() ?? $0 }
                )
            }
            if !asset.relativeFilePath.isEmpty {
                InspectorRow("File") {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(fileLine)
                        if let size = model.fileSize { Text(size) }
                    }
                    .monospacedDigit()
                }
            }
            InspectorRow("Saved") { Text(savedDate) }
            InspectorRow("Note") {
                InlineEditableText(
                    text: Binding(get: { asset.notes }, set: { asset.notes = $0 }),
                    placeholder: "Add a note", axis: .vertical, maxLines: 8
                )
            }
        }
    }

    private var collections: some View {
        CollectionsButton(names: asset.collectionNames, onOpen: onCollections)
    }

    private var tagAction: InspectorRowAction? {
        InspectorRowAction(title: model.isTagging ? "Tagging…" : "Suggest", isAlwaysShown: asset.tags.isEmpty || model.isTagging) {
            model.suggestTags()
        }
    }

    private var sourceAction: InspectorRowAction? {
        guard let url = URL(string: asset.sourceURL), url.scheme?.hasPrefix("http") == true else { return nil }
        return InspectorRowAction(title: "Open") { NSWorkspace.shared.open(url) }
    }

    private var fileLine: String {
        guard asset.imageWidth > 0, asset.imageHeight > 0 else { return asset.fileFormat }
        return "\(asset.fileFormat), \(Int(asset.imageWidth)) × \(Int(asset.imageHeight))"
    }

    private var savedDate: String {
        let day = Date.FormatStyle.dateTime.day().month(.wide)
        let isThisYear = Calendar.current.isDate(asset.dateAdded, equalTo: .now, toGranularity: .year)
        return asset.dateAdded.formatted(isThisYear ? day : day.year())
    }

    // MARK: - Main action

    private var allowsVariation: Bool {
        asset.isPicture && UserDefaults.standard.object(forKey: AIFeatures.variationKey) as? Bool ?? true
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = model.message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(InspectorStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if asset.assetType == .webLink {
                SoftButton(title: "Visit site", icon: .visit) {
                    if let url = URL(string: asset.sourceURL) { NSWorkspace.shared.open(url) }
                }
                .disabled(asset.sourceURL.isEmpty)
            } else if allowsVariation {
                SoftButton(title: model.isGenerating ? "Generating…" : "Generate variation", icon: .generate) {
                    model.generateVariation(into: modelContext)
                }
                .disabled(model.isGenerating)
            }
        }
    }
}

// MARK: - Style

enum InspectorStyle {
    /// Stronger than the page's grey: it stands on the image's colors.
    static let muted = MagpieTheme.fg(0.62)
    /// The size of the system's own inspectors.
    static let text: CGFloat = 12
}

// MARK: - Palette

/// The image's colors as one unbroken strip; a click copies the hex.
private struct InspectorPalette: View {
    let hexes: [String]

    @State private var copied: String?

    private static let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(hexes.prefix(InspectorModel.colorCount).enumerated()), id: \.offset) { _, hex in
                Button { copy(hex) } label: {
                    Rectangle()
                        .fill(Color(hex: hex))
                        .frame(height: 22)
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

// MARK: - Prompt

private struct InspectorPrompt: View {
    let asset: AssetItem
    let model: InspectorModel

    @State private var isEditing = false
    @FocusState private var isFocused: Bool

    private static let font = Font.system(size: InspectorStyle.text)
    private static let lineSpacing: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditing { editor } else { text }
            HStack(spacing: 14) {
                if !asset.prompt.isEmpty {
                    TextLink(title: "Copy prompt") { NSPasteboard.general.setText(asset.prompt) }
                }
                if !asset.relativeFilePath.isEmpty {
                    TextLink(title: describeTitle) { model.describe() }
                        .disabled(model.isDescribing)
                }
            }
        }
        .onChange(of: isFocused) { _, focused in if !focused { isEditing = false } }
        .onChange(of: asset.id) { _, _ in isEditing = false }
    }

    private var describeTitle: String {
        if model.isDescribing { return "Describing…" }
        return asset.prompt.isEmpty ? "Describe with AI" : "Describe again"
    }

    /// Plain text until clicked: a native text view costs a CPU glyph render on
    /// every open and every page (measured).
    private var text: some View {
        Text(asset.prompt.isEmpty ? "Add a prompt" : asset.prompt)
            .font(Self.font)
            .lineSpacing(Self.lineSpacing)
            .foregroundStyle(asset.prompt.isEmpty ? InspectorStyle.muted : MagpieTheme.floatingInk)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { isEditing = true }
    }

    private var editor: some View {
        // The text gives the height, the editor lies on it.
        Text(asset.prompt + " ")
            .font(Self.font)
            .lineSpacing(Self.lineSpacing)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .hidden()
            .overlay {
                TextEditor(text: Binding(get: { asset.prompt }, set: { asset.prompt = $0 }))
                    .font(Self.font)
                    .lineSpacing(Self.lineSpacing)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    // NSTextView's own inset.
                    .padding(.horizontal, -5)
                    .focused($isFocused)
                    .onAppear { isFocused = true }
            }
    }
}

/// A quiet word that does something.
private struct TextLink: View {
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? MagpieTheme.floatingInk : InspectorStyle.muted)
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

/// A label with its value beside it.
private struct InspectorRow<Value: View>: View {
    let label: String
    let action: InspectorRowAction?
    let value: Value

    @State private var isHovered = false

    init(_ label: String, action: InspectorRowAction? = nil, @ViewBuilder value: () -> Value) {
        self.label = label
        self.action = action
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(InspectorStyle.muted)
                .frame(width: 70, alignment: .leading)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action, isHovered || action.isAlwaysShown {
                TextLink(title: action.title, action: action.run)
                    .fixedSize()
            }
        }
        .lineSpacing(1)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// The names, one under the other; a click opens the menu to change them.
private struct CollectionsButton: View {
    let names: [String]
    let onOpen: (CGPoint) -> Void

    @State private var frame: CGRect = .zero

    var body: some View {
        Button { onOpen(CGPoint(x: frame.minX, y: frame.maxY + 6)) } label: {
            VStack(alignment: .leading, spacing: 2) {
                if names.isEmpty {
                    Text("Add to a collection").foregroundStyle(InspectorStyle.muted)
                }
                ForEach(names, id: \.self) { Text($0).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Change collections")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("gallerySpace")) } action: { frame = $0 }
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
            placeholder: "Add tags", axis: .vertical, maxLines: 6, onEnd: commit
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
                    .foregroundStyle(text.isEmpty ? InspectorStyle.muted : MagpieTheme.floatingInk)
                    .lineLimit(maxLines)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
