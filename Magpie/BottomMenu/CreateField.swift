//
//  CreateField.swift
//  Magpie
//
//  What needs only a line of text is asked for in the bottom menu's place: a
//  web address, or the name of a new collection or board.
//  (Design: Cape → "Redesign flow" → 8.2, 8.5, 8.6)
//

import SwiftUI

enum CreateKind {
    case webLink, collection, board

    var icon: MenuIcon {
        switch self {
        case .webLink: return .link
        case .collection: return .collections
        case .board: return .boards
        }
    }

    var prompt: String {
        switch self {
        case .webLink: return "Paste a web address"
        case .collection: return "Collection name"
        case .board: return "Untitled board"
        }
    }

    var actionTitle: String { self == .webLink ? "Add" : "Create" }
}

struct CreateField: View {
    let kind: CreateKind
    /// Names a new collection can't take.
    let takenNames: [String]
    let onCancel: () -> Void
    /// The text, trimmed (empty only for a board), and a collection's emoji.
    let onCreate: (String, _ emoji: String?) -> Void

    @State private var text = ""
    @State private var emoji: String?
    @State private var isPickingEmoji = false
    /// Return was pressed on something that is not an address.
    @State private var isRejected = false
    @FocusState private var isFocused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isTaken: Bool {
        kind == .collection && takenNames.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    private var isReady: Bool {
        switch kind {
        case .webLink: return AssetIngest.webURL(from: trimmed) != nil
        case .collection: return !trimmed.isEmpty && !isTaken
        case .board: return true
        }
    }

    private var problem: String? {
        if isTaken { return "You already have a collection with this name" }
        return isRejected ? "Enter a web address, like linear.app" : nil
    }

    var body: some View {
        HStack(spacing: 0) {
            if kind == .collection {
                emojiButton
            } else {
                MenuGlyph(icon: kind.icon, isFilled: kind != .webLink)
                    .foregroundStyle(MagpieTheme.floatingInk)
                    .frame(width: FloatingMetrics.height)
            }

            TextField("", text: $text, prompt: Text(kind.prompt).foregroundStyle(MagpieTheme.floatingMuted))
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(MagpieTheme.floatingInk)
                .focused($isFocused)
                .accessibilityLabel(kind.prompt)
                .onKeyPress(.escape) {
                    onCancel()
                    return .handled
                }
                .onSubmit(submit)
                .onChange(of: text) { _, _ in isRejected = false }

            BottomMenuButton(icon: .close, title: "Cancel", key: "Esc", action: onCancel)

            Button(action: submit) {
                HStack(spacing: 8) {
                    Text(kind.actionTitle).fontWeight(.medium)
                    Text("↩").opacity(0.6)
                }
                .font(.system(size: FloatingMetrics.panelText))
                .foregroundStyle(MagpieTheme.onInverted)
                .fixedSize()
                .padding(.horizontal, 14)
                .frame(height: 32)
                .invertedSurface(Capsule())
                .opacity(isReady ? 1 : 0.35)
                .contentShape(Capsule())
            }
            .buttonStyle(.microAnimated)
            .focusable(false)
            .disabled(!isReady)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: SearchField.width)
        .overlay(alignment: .top) {
            if let problem {
                HintPill(text: problem)
                    .alignmentGuide(.top) { $0[.bottom] + FloatingMetrics.gap }
                    .transition(.opacity)
            }
        }
        .animation(MagpieTheme.uiMotion, value: problem)
        .onAppear { isFocused = true }
    }

    private var emojiButton: some View {
        Button {
            isFocused = false
            isPickingEmoji = true
        } label: {
            ZStack {
                Circle().fill(MagpieTheme.floatingHighlight)
                if let emoji {
                    Text(emoji).font(.system(size: 17))
                } else {
                    MenuGlyph(icon: .emoji).foregroundStyle(MagpieTheme.floatingInk)
                }
            }
            .frame(width: 32, height: 32)
            .contentShape(Circle())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .linkPointer()
        .help("Choose an emoji")
        .accessibilityLabel(emoji.map { "Emoji \($0), change" } ?? "Choose an emoji")
        .background { EmojiPicker(isPresented: $isPickingEmoji) { emoji = $0 } }
        .onChange(of: isPickingEmoji) { _, isPicking in
            if !isPicking { isFocused = true }
        }
        .padding(.trailing, 8)
    }

    private func submit() {
        guard isReady else {
            isRejected = kind == .webLink && !trimmed.isEmpty
            isFocused = true    // Return would leave the field
            return
        }
        onCreate(trimmed, emoji)
    }
}
