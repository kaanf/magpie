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

enum LibraryCommand: Equatable {
    case newItem, importFiles, webLink
    case open, preview, trash, removeFromCollection, emptyTrash
    case undo, redo, copy, paste, selectAll, find
    case library, collections, back
    case viewOptions, moreColumns, fewerColumns
    case category(SidebarCategory), sort(SortOrder), type(AssetType?), color(BaseColor?)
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
        /// Nothing (viewer, dialog) covers the library.
        var isFree = false
        var hasSelection = false
        var canTrash = false
        var canGoBack = false
        var canRemove = false
        var canEmptyTrash = false
        /// What the library shows; nil on another page.
        var category: SidebarCategory?
        /// Order and filters of the cards on screen; nil without cards.
        var options: LibraryViewOptions?
        /// "Move to Trash": what Undo and Redo would act on; nil for nothing.
        var undoAction: String?
        var redoAction: String?
    }

    var now = Snapshot()
    /// The cursor is in a text field: Undo and Redo are the field's.
    private(set) var isEditingText = false

    @ObservationIgnored private var keyWindow: NSObjectProtocol?
    @ObservationIgnored private var responder: NSKeyValueObservation?

    private init() {
        keyWindow = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { self?.follow(window) }
        }
    }

    private func follow(_ window: NSWindow?) {
        responder = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated {
                let isText = window.firstResponder is NSText
                if let self, self.isEditingText != isText { self.isEditingText = isText }
            }
        }
    }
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
    /// A collection is open that saves can be taken out of.
    let isInCollection: Bool
    let hasTrash: Bool
    let category: SidebarCategory?
    let options: LibraryViewOptions?
    let undo: LibraryUndo
    let cutout: CutoutSession
    /// ⌘Z reaches the library or the viewer.
    let takesUndo: () -> Bool

    private var snapshot: LibraryMenuState.Snapshot {
        let isFree = isFree()
        let selected = isFree && !selection.isEmpty
        let takesUndo = takesUndo()
        // While a picture is cut, only its strokes can be undone.
        let undoAction = cutout.isActive ? (cutout.canUndo ? "Brush Stroke" : nil) : (takesUndo ? undo.undoAction : nil)
        let redoAction = takesUndo && !cutout.isActive ? undo.redoAction : nil
        return .init(hasWindow: true, newTitle: newTitle, isFree: isFree, hasSelection: selected,
                     canTrash: selected || viewerOpen, canGoBack: isFree && canGoBack,
                     canRemove: selected && isInCollection, canEmptyTrash: isFree && hasTrash,
                     category: category, options: options, undoAction: undoAction, redoAction: redoAction)
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            // Not `onChange`: it skips the last of several changes in one frame, and the menu stayed a step behind.
            .task(id: snapshot) { [snapshot] in
                if !Task.isCancelled { LibraryMenuState.shared.now = snapshot }
            }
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
                Button("Open Cumulus Window") { NSWorkspace.shared.open(Bundle.main.bundleURL) }
                    .keyboardShortcut("n")
            }
            Button("Import Files…") { send(.importFiles) }.disabled(!now.isFree)
            Button("Add Web Link…") { send(.webLink) }.disabled(!now.isFree)
            Divider()
            item("Open", .open, "o").disabled(!now.hasSelection)
            item("Quick Look", .preview, "y").disabled(!now.hasSelection)
            Divider()
            // Its key (⌫) is the grid's: in the menu bar it would be taken from text fields.
            Button("Remove from Collection") { send(.removeFromCollection) }.disabled(!now.canRemove)
            item("Move to Trash", .trash, .delete, inText: #selector(NSResponder.deleteToBeginningOfLine(_:)))
                .disabled(!now.canTrash)
            Button("Empty Trash…") { send(.emptyTrash) }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!now.canEmptyTrash)
        }

        // The standard Edit commands, which also act on selected cards. While
        // a text field has the cursor they do what they always do.
        CommandGroup(replacing: .undoRedo) {
            item(title("Undo", now.undoAction), .undo, "z", inText: Selector(("undo:")))
                .disabled(!state.isEditingText && now.undoAction == nil)
            Button(title("Redo", now.redoAction)) { send(.redo, inText: Selector(("redo:"))) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!state.isEditingText && now.redoAction == nil)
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

        // The bottom menu has icons only: here its choices have names.
        CommandGroup(replacing: .sidebar) {
            Group {
                Button("View Options…") { send(.viewOptions) }
                Divider()
                choice("All Saves", .category(.all), isOn: now.category == .all)
                choice("Unsorted", .category(.unsorted), isOn: now.category == .unsorted)
                choice("Trash", .category(.trash), isOn: now.category == .trash)
                Divider()
            }
            .disabled(!now.isFree)
            Group {
                Menu("Sort By") {
                    choice("Newest First", .sort(.mostRecent), isOn: now.options?.sort == .mostRecent)
                    choice("Oldest First", .sort(.oldestFirst), isOn: now.options?.sort == .oldestFirst)
                    choice("Name A–Z", .sort(.nameAZ), isOn: now.options?.sort == .nameAZ)
                    choice("Name Z–A", .sort(.nameZA), isOn: now.options?.sort == .nameZA)
                }
                Menu("Type") {
                    choice("Any Type", .type(nil), isOn: now.options != nil && now.options?.type == nil)
                    Divider()
                    ForEach(AssetType.searchable, id: \.self) { type in
                        choice(type.pluralName, .type(type), isOn: now.options?.type == type)
                    }
                }
                Menu("Color") {
                    choice("Any Color", .color(nil), isOn: now.options != nil && now.options?.color == nil)
                    Divider()
                    ForEach(BaseColor.allCases) { color in
                        choice(color.label, .color(color), isOn: now.options?.color == color)
                    }
                }
                Divider()
                Button("More Columns") { send(.moreColumns) }
                Button("Fewer Columns") { send(.fewerColumns) }
            }
            .disabled(!now.isFree || now.options == nil)
            Divider()
            Menu("Theme") {
                ForEach([ThemeMode.system, .light, .dark], id: \.self) { mode in
                    Toggle(mode.shortTitle, isOn: Binding { ThemeStore.shared.mode == mode } set: { _ in ThemeStore.shared.setMode(mode) })
                }
            }
        }

        CommandMenu("Go") {
            item("Library", .library, "1").disabled(!now.isFree)
            item("Collections", .collections, "2").disabled(!now.isFree)
            item("Trash", .category(.trash), "3").disabled(!now.isFree)
            Divider()
            item("Back to Collections", .back, .leftArrow, inText: #selector(NSResponder.moveToBeginningOfLine(_:)))
                .disabled(!now.canGoBack)
        }

        CommandGroup(replacing: .help) {
            item("Keyboard Shortcuts", .shortcuts, "k")
            Button("Welcome to Cumulus") { NotificationCenter.default.post(name: .magpieOpenWelcome, object: nil) }
                .disabled(!now.isFree)
        }
    }

    /// "Undo Move to Trash". In a text field it is the field's own undo, which has no name.
    private func title(_ verb: String, _ action: String?) -> String {
        guard !state.isEditingText, let action else { return verb }
        return "\(verb) \(action)"
    }

    /// One of several, with a check on the current one.
    private func choice(_ title: String, _ command: LibraryCommand, isOn: Bool) -> some View {
        Toggle(title, isOn: Binding { isOn } set: { _ in send(command) })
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
