//
//  MagpieCommands.swift
//  Magpie
//
//  The menu bar. Every command of the library is listed here with its key,
//  because that is where Mac users look for shortcuts. The menus can't reach
//  the gallery's state, so they post a `LibraryCommand`, and the gallery tells
//  them what is possible right now through `LibraryMenuState`.
//
//  Keys: only letters, digits, arrows and named keys. "/" or "[" need Shift or
//  Option on Turkish and German keyboards, so they are not used.
//

import Carbon.HIToolbox
import SwiftUI

enum LibraryCommand {
    case newItem, importFiles, webLink
    case open, preview, trash
    case undo, redo, copy, paste, selectAll, find
    case library, collections, boards, back
    case shortcuts
}

extension Notification.Name {
    /// A menu command for the window; `object` is the `LibraryCommand`.
    static let magpieCommand = Notification.Name("magpieCommand")
}

/// What the menus may offer right now. Written by `LibraryMenuSync`.
@Observable
final class LibraryMenuState {
    static let shared = LibraryMenuState()

    struct Snapshot: Equatable {
        /// False once the window is closed (the app keeps running).
        var hasWindow = false
        var newTitle = "Add to Library…"
        /// Nothing (viewer, board, dialog) covers the library.
        var isFree = false
        var hasSelection = false
        var canTrash = false
        var canGoBack = false
    }

    var now = Snapshot()
}

/// Keeps the menus in step with the gallery. A view of its own: it reads the
/// selection, which the gallery's body must not.
struct LibraryMenuSync: View {
    let selection: LibrarySelection
    let newTitle: String
    /// Read in its own body: the gallery does not follow the open panel.
    let isFree: () -> Bool
    let viewerOpen: Bool
    let canGoBack: Bool

    private var snapshot: LibraryMenuState.Snapshot {
        let isFree = isFree()
        let selected = isFree && !selection.isEmpty
        return .init(hasWindow: true, newTitle: newTitle, isFree: isFree, hasSelection: selected,
                     canTrash: selected || viewerOpen, canGoBack: isFree && canGoBack)
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: snapshot, initial: true) { _, new in LibraryMenuState.shared.now = new }
            .onDisappear { LibraryMenuState.shared.now = .init() }
    }
}

struct MagpieCommands: Commands {
    private let state = LibraryMenuState.shared

    var body: some Commands {
        let now = state.now

        CommandGroup(replacing: .newItem) {
            if now.hasWindow {
                item(now.newTitle, .newItem, "n").disabled(!now.isFree)
            } else {
                // Same as clicking the Dock icon.
                Button("Open Magpie Window") { NSWorkspace.shared.open(Bundle.main.bundleURL) }
                    .keyboardShortcut("n")
            }
            Button("Import Files…") { send(.importFiles) }.disabled(!now.isFree)
            Button("Add Web Link…") { send(.webLink) }.disabled(!now.isFree)
            Divider()
            item("Open", .open, "o").disabled(!now.hasSelection)
            item("Quick Look", .preview, "y").disabled(!now.hasSelection)
            Divider()
            item("Move to Trash", .trash, .delete, inText: #selector(NSResponder.deleteToBeginningOfLine(_:)))
                .disabled(!now.canTrash)
        }

        // The standard Edit commands, which also act on selected cards. While
        // a text field has the cursor they do what they always do.
        CommandGroup(replacing: .undoRedo) {
            item("Undo", .undo, "z", inText: Selector(("undo:")))
            Button("Redo") { send(.redo, inText: Selector(("redo:"))) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x")
            item("Copy", .copy, "c", inText: #selector(NSText.copy(_:)))
            item("Paste", .paste, "v", inText: #selector(NSText.paste(_:)))
            item("Select All", .selectAll, "a", inText: #selector(NSText.selectAll(_:)))
            Divider()
            item("Find", .find, "f").disabled(!now.isFree)
        }

        CommandMenu("Go") {
            item("Library", .library, "1").disabled(!now.isFree)
            item("Collections", .collections, "2").disabled(!now.isFree)
            item("Boards", .boards, "3").disabled(!now.isFree)
            Divider()
            item("Back to Collections", .back, .leftArrow, inText: #selector(NSResponder.moveToBeginningOfLine(_:)))
                .disabled(!now.canGoBack)
        }

        CommandGroup(replacing: .help) {
            item("Keyboard Shortcuts", .shortcuts, "k")
        }
    }

    private func item(_ title: String, _ command: LibraryCommand, _ key: KeyEquivalent,
                      inText: Selector? = nil) -> some View {
        Button(title) { send(command, inText: inText) }
            .keyboardShortcut(key, modifiers: .command)
    }

    /// `inText`: what the same key does while text is being edited.
    private func send(_ command: LibraryCommand, inText: Selector? = nil) {
        if let inText, NSApp.keyWindow?.firstResponder is NSText {
            NSApp.sendAction(inText, to: nil, from: nil)
            return
        }
        NotificationCenter.default.post(name: .magpieCommand, object: command)
    }
}

// MARK: - Zoom In key

/// ⌘+ where "+" (or "=", its key on US keyboards) can be typed without Shift.
/// On Turkish Q it can't: ⌘⇧4 belongs to macOS's screenshots, and the system
/// turned the menu's key into ⌘:. There "*", right beside "-", is used.
enum ZoomInKey {
    private static let usesStar: Bool = {
        let plain = unshiftedCharacters()
        return !plain.contains("+") && !plain.contains("=") && plain.contains("*")
    }()

    static var label: String { usesStar ? "⌘*" : "⌘+" }

    static var shortcut: KeyboardShortcut {
        usesStar
            ? KeyboardShortcut("*", modifiers: .command, localization: .custom)
            : KeyboardShortcut("+", modifiers: .command)
    }

    /// What the main keys type without modifiers in the current layout.
    private static func unshiftedCharacters() -> Set<String> {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return ["+"] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var result: Set<String> = []
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for key in UInt16(0)..<51 {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &length, &chars)
                if status == noErr, length > 0 { result.insert(String(utf16CodeUnits: chars, count: length)) }
            }
        }
        return result
    }
}
