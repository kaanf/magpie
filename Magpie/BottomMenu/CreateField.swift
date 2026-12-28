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
    @Binding var emoji: String?
    /// The emoji panel is open above the menu.
    @Binding var isPickingEmoji: Bool
    let onCancel: () -> Void
    /// The text, trimmed (empty only for a board).
    let onCreate: (String) -> Void

    @State private var text = ""
    /// Return was pressed on something that is not an address.
    @State private var isRejected = false
    @FocusState private var isFocused: Bool
    @Environment(\.menuPicture) private var picture

    private var trimmed: String { (picture?.text ?? text).trimmingCharacters(in: .whitespacesAndNewlines) }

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
        // Its place is the panel's.
        if isPickingEmoji { return nil }
        if isTaken { return "You already have a collection with this name" }
        return isRejected ? "Enter a web address, like linear.app" : nil
    }

    var body: some View {
        HStack(spacing: 0) {
            if kind == .collection {
                emojiButton.menuPiece()
            } else {
                MenuGlyph(icon: kind.icon, isFilled: kind != .webLink)
                    .foregroundStyle(MagpieTheme.floatingInk)
                    .frame(width: FloatingMetrics.height)
                    .menuPiece()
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
                .menuText(text, prompt: kind.prompt)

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
            .menuPiece()
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: SearchField.width)
        .overlay(alignment: .top) {
            if let problem {
                // An alignment guide was ignored here: the pill covered the text.
                HintPill(text: problem)
                    .offset(y: -(HintPill.height + FloatingMetrics.gap))
                    .transition(.opacity)
            }
        }
        .animation(MagpieTheme.uiMotion, value: problem)
        .onAppear {
            isFocused = true
            if kind == .collection { EmojiCatalog.shared.load() }
            #if DEBUG
            // Screenshot hook: `-debugOpenMenu newCollection -debugText "Typography"`
            text = UserDefaults.standard.string(forKey: "debugText") ?? ""
            #endif
        }
    }

    private var emojiButton: some View {
        Button {
            withAnimation(MagpieTheme.menuMotion) { isPickingEmoji.toggle() }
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
        .onChange(of: isPickingEmoji) { _, isPicking in
            guard !isPicking else { return }
            isFocused = true
            // A field selects its text when it gets the focus: the next letter
            // would replace the name.
            DispatchQueue.main.async {
                guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
                editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            }
        }
        .padding(.trailing, 8)
    }

    private func submit() {
        guard isReady else {
            isRejected = kind == .webLink && !trimmed.isEmpty
            isFocused = true    // Return would leave the field
            return
        }
        onCreate(trimmed)
    }
}
