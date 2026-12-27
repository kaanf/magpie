//
//  CustomContextMenu.swift
//  Magpie
//
//  A custom right-click menu (dark, rounded, dimmed backdrop) that replaces the
//  native macOS context menu — matching the reference look.
//

import SwiftUI
import AppKit

// MARK: - Right-click detection

/// Transparent overlay that reports right-clicks (and control-clicks) without
/// swallowing left-clicks or hover. It reports where inside itself the click
/// landed as a fraction of its size (0…1), so the caller can map it onto the
/// SwiftUI frame — that stays correct under the global UI zoom.
struct RightClickCatcher: NSViewRepresentable {
    var onRightClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ClickView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ClickView)?.onRightClick = onRightClick
    }

    private final class ClickView: NSView {
        var onRightClick: ((CGPoint) -> Void)?

        override var isFlipped: Bool { true }

        // Only claim the hit for right / control clicks; pass everything else
        // (left click, hover) through to the SwiftUI content underneath.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let isRight = event.type == .rightMouseDown || event.type == .rightMouseUp
            let isControlLeft = (event.type == .leftMouseDown || event.type == .leftMouseUp)
                && event.modifierFlags.contains(.control)
            return (isRight || isControlLeft) ? self : nil
        }

        private func report(_ event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            let w = max(bounds.width, 1), h = max(bounds.height, 1)
            onRightClick?(CGPoint(x: min(max(p.x / w, 0), 1), y: min(max(p.y / h, 0), 1)))
        }

        override func rightMouseDown(with event: NSEvent) {
            report(event)
        }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) {
                report(event)
            } else {
                super.mouseDown(with: event)
            }
        }
    }
}

extension View {
    /// Reports a right-click with the pointer location in the given space.
    func onRightClick(in space: CoordinateSpace, perform: @escaping (CGPoint) -> Void) -> some View {
        overlay(
            GeometryReader { proxy in
                RightClickCatcher { unit in
                    let frame = proxy.frame(in: space)
                    perform(CGPoint(x: frame.minX + unit.x * frame.width,
                                    y: frame.minY + unit.y * frame.height))
                }
            }
        )
    }
}

/// Places a menu with its top-left corner just below-right of the pointer,
/// flipping left / up when it would run off the container. The menu is
/// measured first, so there is no estimating and no jump.
struct MenuAnchorLayout: Layout {
    let point: CGPoint
    var margin: CGFloat = 8
    /// Always above the point (menus of the bottom bar).
    var above = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let menu = subviews.first else { return }
        let size = menu.sizeThatFits(.unspecified)
        var x = point.x + 2
        var y = point.y + 2
        if x + size.width > bounds.width - margin { x = point.x - size.width - 2 }
        if above || y + size.height > bounds.height - margin { y = point.y - size.height - 2 }
        x = min(max(margin, x), max(margin, bounds.width - size.width - margin))
        y = min(max(margin, y), max(margin, bounds.height - size.height - margin))
        menu.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
    }
}

// MARK: - Menu model

/// One line of a Magpie menu: an action, a fly-out submenu, a divider or a
/// custom view (e.g. an inline name field). `id` is derived from the title so
/// it stays stable when the menu is rebuilt (hover / open-submenu state).
struct MenuEntry: Identifiable {
    enum Kind {
        case action(() -> Void)
        case submenu([MenuEntry])
        case divider
        case custom(AnyView)
    }

    var id: String
    var title: String = ""
    /// Faint text on the right ("CLAUDE.md", "Codex · Cursor").
    var detail: String? = nil
    var icon: String? = nil
    var isDestructive = false
    var isChecked = false
    /// Close the whole menu after the action runs.
    var dismisses = true
    var kind: Kind

    static func action(_ title: String, detail: String? = nil, icon: String? = nil,
                       destructive: Bool = false, checked: Bool = false, dismisses: Bool = true,
                       _ action: @escaping () -> Void) -> MenuEntry {
        MenuEntry(id: "a:" + title, title: title, detail: detail, icon: icon,
                  isDestructive: destructive, isChecked: checked, dismisses: dismisses,
                  kind: .action(action))
    }

    static func submenu(_ title: String, icon: String? = nil, _ entries: [MenuEntry]) -> MenuEntry {
        MenuEntry(id: "s:" + title, title: title, icon: icon, kind: .submenu(entries))
    }

    static func divider(_ tag: String) -> MenuEntry {
        MenuEntry(id: "d:" + tag, kind: .divider)
    }

    static func custom<V: View>(_ id: String, _ view: V) -> MenuEntry {
        MenuEntry(id: "c:" + id, kind: .custom(AnyView(view)))
    }
}

// MARK: - Shared menu palette + chrome

/// Menu colours. Menus follow the app theme (dark values are the original
/// dark panel from the design); the highlighted row is Magpie blue.
struct MenuPalette {
    var panel: Color { MagpieTheme.adaptive(light: Color(white: 0.985).opacity(0.96), dark: Color(red: 30/255, green: 30/255, blue: 33/255).opacity(0.96)) }
    var stroke: Color { MagpieTheme.fg(0.08) }
    var label: Color { MagpieTheme.gray(238/255) }
    var detail: Color { MagpieTheme.fg(0.45) }
    var detailHighlighted: Color { Color(red: 219/255, green: 232/255, blue: 255/255) }
    var divider: Color { MagpieTheme.fg(0.10) }
    var highlight: Color { MagpieTheme.accent }
    var destructive: Color { MagpieTheme.adaptive(light: Color(red: 210/255, green: 48/255, blue: 54/255), dark: Color(red: 1.0, green: 123/255, blue: 123/255)) }
    var destructiveHighlight: Color { Color(red: 229/255, green: 72/255, blue: 77/255) }
}

extension View {
    /// Rounded panel background and hairline border of every menu (no shadow:
    /// the border and the dimmed backdrop already lift it off the page).
    func menuPanelChrome(_ palette: MenuPalette = MenuPalette()) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(palette.panel)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.stroke, lineWidth: 0.5)
            )
    }
}

/// A thin separator between groups of rows.
private struct MenuDivider: View {
    let palette = MenuPalette()
    var body: some View {
        // Etched, Aqua-style: dark line over a light one.
        EtchedDivider()
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
    }
}

// MARK: - Menu panel

/// The menu panel: rows highlight in blue under the pointer; a submenu row
/// opens its entries in a second panel beside this one.
struct MagpieMenu: View {
    let entries: [MenuEntry]
    /// Narrowest the panel gets; it grows to fit its longest row.
    var minWidth: CGFloat = 180
    /// Open submenus to the left (when the menu sits near the right edge).
    var submenuOnLeft = false
    let onDismiss: () -> Void

    @State private var hovered: String?
    #if DEBUG
    // Screenshot hook: `-debugOpenSubmenu "s:Add to collection"`
    @State private var openSubmenu: String? = UserDefaults.standard.string(forKey: "debugOpenSubmenu")
    #else
    @State private var openSubmenu: String?
    #endif

    /// Panel padding (5) + gap between the two panels (4).
    private let submenuGap: CGFloat = 9

    var body: some View {
        VStack(spacing: 0) {
            ForEach(entries) { entry in
                switch entry.kind {
                case .divider:
                    MenuDivider()
                case .custom(let view):
                    view
                case .action(let action):
                    Button {
                        action()
                        if entry.dismisses { onDismiss() }
                    } label: {
                        MenuRowLabel(entry: entry, isHighlighted: hovered == entry.id, showsChevron: false)
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside {
                            hovered = entry.id
                            openSubmenu = nil
                        } else if hovered == entry.id {
                            hovered = nil
                        }
                    }
                case .submenu(let children):
                    Button {
                        openSubmenu = entry.id
                    } label: {
                        MenuRowLabel(entry: entry,
                                     isHighlighted: hovered == entry.id || openSubmenu == entry.id,
                                     showsChevron: true)
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside {
                            hovered = entry.id
                            openSubmenu = entry.id
                        }
                    }
                    // The fly-out hangs beside the row, outside the panel; its
                    // first row lines up with this one.
                    .overlay {
                        if openSubmenu == entry.id {
                            FlyoutLayout(onLeft: submenuOnLeft, gap: submenuGap) {
                                MagpieMenu(entries: children, minWidth: minWidth, onDismiss: onDismiss)
                            }
                            .transition(.opacity)
                        }
                    }
                    .zIndex(openSubmenu == entry.id ? 1 : 0)
                }
            }
        }
        .frame(minWidth: minWidth - 10)
        .padding(5)
        .fixedSize()
        .menuPanelChrome()
    }
}

/// Puts a fly-out beside its row, outside the panel: to the right (or left)
/// with `gap` between the row and the fly-out, its first row level with this
/// one. Measures the fly-out, so no width has to be known in advance.
struct FlyoutLayout: Layout {
    let onLeft: Bool
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let menu = subviews.first else { return }
        let size = menu.sizeThatFits(.unspecified)
        let x = onLeft ? bounds.minX - gap - size.width : bounds.maxX + gap
        // The fly-out's own 5 pt padding sits above its first row.
        menu.place(at: CGPoint(x: x, y: bounds.minY - 5), proposal: ProposedViewSize(size))
    }
}

/// The look of one menu row: title, optional leading icon, faint detail text,
/// check mark or submenu chevron, blue pill when highlighted.
struct MenuRowLabel: View {
    let entry: MenuEntry
    let isHighlighted: Bool
    let showsChevron: Bool
    private let palette = MenuPalette()

    var body: some View {
        let ink: Color = isHighlighted ? .white : (entry.isDestructive ? palette.destructive : palette.label)
        HStack(spacing: 8) {
            if let icon = entry.icon {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 14)
            }
            Text(entry.title)
                .font(.system(size: 13))
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 16)
            if let detail = entry.detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(isHighlighted ? palette.detailHighlighted : palette.detail)
                    .lineLimit(1)
                    .fixedSize()
            }
            if entry.isChecked {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
            }
            if showsChevron {
                // Classic Aqua submenu arrow: a solid triangle.
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 8))
            }
        }
        .foregroundStyle(ink)
        .shadow(color: isHighlighted ? MagpieTheme.aquaNavy.opacity(0.4) : .clear, radius: 0, y: -0.5)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background {
            // Glossy Aqua highlight bar (red for destructive rows).
            if isHighlighted {
                AquaHighlightBar(shape: RoundedRectangle(cornerRadius: 5, style: .continuous), destructive: entry.isDestructive)
            }
        }
        .contentShape(Rectangle())
    }
}

/// "New collection…" row that turns into an inline name field.
private struct NewCollectionMenuField: View {
    let onCreate: (String) -> Void
    @State private var isEditing = false
    @State private var name = ""
    @State private var isHovered = false
    @FocusState private var focused: Bool
    private let palette = MenuPalette()

    var body: some View {
        if isEditing {
            TextField("Collection name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(palette.label)
                .focused($focused)
                .onSubmit {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onCreate(trimmed) }
                    isEditing = false
                    name = ""
                }
                .onExitCommand { isEditing = false }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .aquaField(focused: focused)
                .onAppear { DispatchQueue.main.async { focused = true } }
        } else {
            Button {
                isEditing = true
            } label: {
                MenuRowLabel(entry: .action("New collection…") {}, isHighlighted: isHovered, showsChevron: false)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Add (+) menu

/// The menu shown by the toolbar "+" button.
struct AddMenuView: View {
    let isDarkMode: Bool
    let onDismiss: () -> Void
    let onImport: () -> Void
    let onWebLink: () -> Void
    let onCodeSnippet: () -> Void
    let onSkill: () -> Void
    let onMCPServer: () -> Void

    var body: some View {
        var entries: [MenuEntry] = [
            .action("Import files…", detail: "Images, video", onImport),
            .action("Web link", onWebLink),
        ]
        if AppFeatures.textAssets {
            entries += [
                .action("Code snippet", onCodeSnippet),
                .divider("1"),
                .action("Skill", detail: "SKILL.md", onSkill),
                .action("MCP server", onMCPServer),
            ]
        }
        return MagpieMenu(entries: entries, onDismiss: onDismiss)
    }
}

// MARK: - Library switcher menu

/// The menu under the "My Library" capsule: every library (a check marks the
/// open one), plus creating or importing a library.
struct LibraryMenuView: View {
    let isDarkMode: Bool
    let libraries: [Library]
    let activeID: UUID?
    let onSelect: (Library) -> Void
    let onNewLibrary: () -> Void
    let onImport: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        var entries: [MenuEntry] = libraries.map { library in
            var entry = MenuEntry.action(library.name, checked: library.id == activeID) {
                onSelect(library)
            }
            entry.id = "lib:" + library.id.uuidString
            return entry
        }
        entries.append(.divider("1"))
        entries.append(.action("New library", onNewLibrary))
        entries.append(.action("Import library…", detail: "ZIP", onImport))
        return MagpieMenu(entries: entries, onDismiss: onDismiss)
    }
}

// MARK: - Asset right-click menu

struct AssetContextMenuView: View {
    let asset: AssetItem
    let isDarkMode: Bool
    let collections: [String]
    /// Create a brand-new collection object with this name (the row also assigns
    /// the asset to it). Lets you make a collection straight from the right-click
    /// menu instead of having to open the inspector first.
    let onCreateCollection: (String) -> Void
    let isTrash: Bool
    var submenuOnLeft = false

    let onOpen: () -> Void
    let onCopyPrompt: () -> Void
    let onCopyImage: (() -> Void)?
    let onRevealInFinder: (() -> Void)?
    let onDuplicate: () -> Void
    let onExport: (() -> Void)?
    let onTrash: () -> Void
    let onRestore: () -> Void
    let onDeletePermanently: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        MagpieMenu(entries: entries, submenuOnLeft: submenuOnLeft, onDismiss: onDismiss)
    }

    private var entries: [MenuEntry] {
        if isTrash {
            return [
                .action("Restore", onRestore),
                .divider("1"),
                .action("Delete permanently", detail: "⌘⌫", destructive: true, onDeletePermanently),
            ]
        }

        var list: [MenuEntry] = [.action("Open", detail: "↩", onOpen), .divider("1")]
        if !asset.prompt.isEmpty { list.append(.action("Copy prompt", onCopyPrompt)) }
        if let onCopyImage { list.append(.action("Copy image", detail: "⌘C", onCopyImage)) }
        list.append(.submenu("Add to collection", collectionEntries))
        list.append(.divider("2"))
        list.append(.action("Duplicate", onDuplicate))
        if let onRevealInFinder { list.append(.action("Reveal in Finder", onRevealInFinder)) }
        if let onExport { list.append(.action("Export…", onExport)) }
        list.append(.divider("3"))
        list.append(.action("Move to Trash", detail: "⌘⌫", destructive: true, onTrash))
        return list
    }

    /// Collections submenu: tap toggles membership and keeps the menu open, so
    /// several collections can be ticked in one go.
    private var collectionEntries: [MenuEntry] {
        var list: [MenuEntry] = [
            .custom("new", NewCollectionMenuField { name in
                onCreateCollection(name)
                if !asset.inCollection(name) { asset.toggleCollection(name) }
                onDismiss()
            }),
        ]
        if !collections.isEmpty {
            list.append(.divider("c1"))
            for name in collections {
                list.append(.action(name, checked: asset.collectionNames.contains(name), dismisses: false) {
                    asset.toggleCollection(name)
                })
            }
        }
        if !asset.collectionNames.isEmpty {
            list.append(.divider("c2"))
            list.append(.action("Remove from all") { asset.setCollections([]) })
        }
        return list
    }
}

// MARK: - Menu for several selected cards

/// Entries for a selection of several cards. `collectionsOnly` = just the
/// collection list (the bottom bar's "Add to Collection").
struct SelectionMenuView: View {
    let assets: [AssetItem]
    let collections: [String]
    let isTrash: Bool
    let collectionsOnly: Bool
    var submenuOnLeft = false
    let onCopy: () -> Void
    /// Adds every card to the collection, or removes them if all are in it.
    let onToggleCollection: (String) -> Void
    let onNewCollection: (String) -> Void
    let onTrash: () -> Void
    let onRestore: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        MagpieMenu(entries: collectionsOnly ? collectionEntries : entries,
                   submenuOnLeft: submenuOnLeft, onDismiss: onDismiss)
    }

    private var entries: [MenuEntry] {
        if isTrash {
            return [
                .action("Restore \(assets.count) items", onRestore),
                .divider("1"),
                .action("Delete permanently", detail: "⌘⌫", destructive: true, onTrash),
            ]
        }
        return [
            .action("Copy \(assets.count) items", detail: "⌘C", onCopy),
            .submenu("Add to collection", collectionEntries),
            .divider("1"),
            .action("Move to Trash", detail: "⌘⌫", destructive: true, onTrash),
        ]
    }

    private var collectionEntries: [MenuEntry] {
        var list: [MenuEntry] = [
            .custom("new", NewCollectionMenuField { name in
                onNewCollection(name)
                onDismiss()
            }),
        ]
        if !collections.isEmpty { list.append(.divider("c1")) }
        for name in collections {
            list.append(.action(name, checked: assets.allSatisfy { $0.inCollection(name) }) {
                onToggleCollection(name)
            })
        }
        return list
    }
}
