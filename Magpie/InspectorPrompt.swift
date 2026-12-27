//
//  InspectorPrompt.swift
//  Magpie
//
//  The prompt of the open asset and what AI does with it: describe the picture,
//  make variations. (Design: Cape → "Redesign flow" → 11.1, 11.5)
//

import SwiftUI
import SwiftData

struct InspectorPrompt: View {
    let asset: AssetItem
    let model: InspectorModel
    let variations: VariationMaker

    @Environment(\.modelContext) private var modelContext
    @AppStorage(AIFeatures.variationKey) private var allowsVariation = true
    @State private var isEditing = false
    @State private var isCopied = false
    @State private var asksForVariation = false
    @FocusState private var isFocused: Bool

    private static let font = Font.system(size: InspectorStyle.text)
    private static let lineSpacing: CGFloat = 3
    private static let buttonHeight: CGFloat = 28

    private var isDescribing: Bool { model.describingID == asset.id }
    /// Has a picture AI can look at.
    private var canDescribe: Bool {
        (asset.isPicture || asset.assetType == .webLink) && !asset.relativeFilePath.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            Group {
                if isDescribing {
                    ShimmerLines()
                } else if isEditing {
                    editor
                } else {
                    text
                }
            }
            .padding(.top, 4)
            if let message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(InspectorStyle.muted)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            buttons
                .padding(.horizontal, -4)
                .padding(.top, 10)
                .padding(.bottom, 8)
                // Keeps the box's height while its text is edited.
                .opacity(isEditing || isDescribing ? 0 : 1)
                .disabled(isEditing || isDescribing)
        }
        .padding(.top, 10)
        .inspectorBox(isFocused: isEditing)
        .onChange(of: isFocused) { _, focused in if !focused { isEditing = false } }
        .onChange(of: asset.id) { _, _ in
            isEditing = false
            isCopied = false
            asksForVariation = false
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { isCopied = false }
        }
    }

    private var message: String? {
        if isDescribing { return nil }
        return model.message ?? variations.errors[asset.familyID]
    }

    private var title: some View {
        HStack {
            Text(isDescribing ? "Describing…" : asset.isPicture ? "Image prompt" : "Prompt")
                .fontWeight(.semibold)
            Spacer()
            if isDescribing {
                InspectorTextButton(title: "Stop") { model.stopDescribing() }
            } else if model.canUndoDescription(of: asset), !isEditing {
                InspectorTextButton(title: "Undo") { model.undoDescription() }
            }
        }
    }

    // MARK: - Text

    private var placeholder: String {
        guard canDescribe else { return "Write a prompt" }
        if !model.isConnected { return "Connect an AI provider to describe images and generate variations." }
        return "Write a prompt, or let AI describe the image"
    }

    /// Plain text until clicked: a native text view costs a CPU glyph render on
    /// every open and every page (measured).
    private var text: some View {
        Text(asset.prompt.isEmpty ? placeholder : asset.prompt)
            .font(Self.font)
            .lineSpacing(Self.lineSpacing)
            .foregroundStyle(asset.prompt.isEmpty ? InspectorStyle.muted : MagpieTheme.floatingInk)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture {
                model.forgetDescription()
                isEditing = true
            }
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

    // MARK: - Buttons

    private var buttons: some View {
        HStack(spacing: 2) {
            if isCopied {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                    Text("Copied")
                }
                .fontWeight(.medium)
                .padding(.horizontal, 6)
            } else {
                if !asset.prompt.isEmpty {
                    IconButton(icon: .copy, title: "Copy prompt") {
                        NSPasteboard.general.setText(asset.prompt)
                        isCopied = true
                    }
                }
                // Without a prompt the main button of a picture does this.
                if canDescribe, model.canDescribe, !asset.prompt.isEmpty || !asset.isPicture {
                    IconButton(icon: .again, title: asset.prompt.isEmpty ? "Describe with AI" : "Describe again") { describe() }
                }
            }
            Spacer(minLength: 4)
            mainButton
        }
        .frame(height: Self.buttonHeight)
    }

    @ViewBuilder
    private var mainButton: some View {
        if asset.assetType == .webLink {
            SmallPill(title: "Visit site", icon: .visit) {
                if let url = URL(string: asset.sourceURL) { NSWorkspace.shared.open(url) }
            }
            .disabled(asset.sourceURL.isEmpty)
        } else if canDescribe {
            if asset.prompt.isEmpty, model.canDescribe {
                SmallPill(title: "Describe image", icon: .generate) { describe() }
            } else if !model.isConnected || asset.prompt.isEmpty {
                SmallPill(title: "Open AI settings") { InspectorModel.openAISettings() }
            } else if allowsVariation {
                SmallPill(title: "Generate variation", icon: .generate, isOn: asksForVariation) { asksForVariation = true }
                    .disabled(variations.jobs[asset.familyID] != nil)
                    .popover(isPresented: $asksForVariation, arrowEdge: .bottom) {
                        VariationPopover(providers: model.imageProviders) { request in
                            asksForVariation = false
                            if let request {
                                model.forgetMessage()
                                variations.make(request, of: asset, into: modelContext)
                            }
                        }
                        .magpieColorScheme()
                    }
            }
        }
    }

    private func describe() {
        variations.clearError(of: asset)
        model.describe()
    }
}

private struct IconButton: View {
    let icon: MenuIcon
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            MenuGlyph(icon: icon, size: 12)
                .foregroundStyle(isHovered ? MagpieTheme.floatingInk : InspectorStyle.muted)
                .frame(width: 28, height: 28)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(MagpieTheme.floatingHighlight)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Stands for text that is being written.
private struct ShimmerLines: View {
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 10) {
                ForEach([0.96, 1, 0.62], id: \.self) { width in
                    Capsule()
                        .fill(MagpieTheme.fg(0.10))
                        .overlay { Shimmer(color: MagpieTheme.fg(0.22)) }
                        .clipShape(Capsule())
                        .frame(width: geometry.size.width * width, height: 8)
                }
            }
        }
        .frame(height: 44)
        .padding(.top, 6)
        .accessibilityHidden(true)
    }
}

/// A band of light passing over, again and again.
struct Shimmer: View {
    let color: Color

    private static let duration = 1.4

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            TimelineView(.animation(paused: MotionPreference.isReduced)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let phase = MotionPreference.isReduced ? 0.5 : time.truncatingRemainder(dividingBy: Self.duration) / Self.duration
                LinearGradient(colors: [color.opacity(0), color, color.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width * 0.7)
                    .offset(x: width * (1.7 * phase - 0.7))
            }
        }
        .allowsHitTesting(false)
    }
}
