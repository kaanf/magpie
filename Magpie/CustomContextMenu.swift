//
//  CustomContextMenu.swift
//  Magpie
//
//  Magpie's own menus (right-click, "+", collections of a selection) on the
//  same surface as the bottom menu. (Design: Cape → "Redesign flow" → 3.4)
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
    /// Its right edge at the point: menus of a button at the page's right.
    var alignsRight = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let menu = subviews.first else { return }
        let size = menu.sizeThatFits(.unspecified)
        var x = point.x + 2
        var y = point.y + 2
        if alignsRight { x = point.x - size.width }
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
    /// Round picture before the title (collections).
    var cover: CollectionCover? = nil
    /// Makes a taller row: the target's icon, and what it writes below the title.
    var export: ExportTarget? = nil
    var isDestructive = false
    var isChecked = false
    /// Close the whole menu after the action runs.
    var dismisses = true
    var kind: Kind

    static func action(_ title: String, detail: String? = nil, cover: CollectionCover? = nil,
                       destructive: Bool = false, checked: Bool = false, dismisses: Bool = true,
                       _ action: @escaping () -> Void) -> MenuEntry {
        MenuEntry(id: "a:" + title, title: title, detail: detail, cover: cover,
                  isDestructive: destructive, isChecked: checked, dismisses: dismisses,
                  kind: .action(action))
    }

    /// The ways to export a collection.
    static func exports(_ onPick: @escaping (ExportTarget) -> Void) -> [MenuEntry] {
        ExportTarget.allCases.map { target in
            var entry = MenuEntry.action(target.title) { onPick(target) }
            entry.export = target
            return entry
        }
    }

    static func submenu(_ title: String, _ entries: [MenuEntry]) -> MenuEntry {
        MenuEntry(id: "s:" + title, title: title, kind: .submenu(entries))
    }

    static func divider(_ tag: String) -> MenuEntry {
        MenuEntry(id: "d:" + tag, kind: .divider)
    }

    static func custom<V: View>(_ id: String, _ view: V) -> MenuEntry {
        MenuEntry(id: "c:" + id, kind: .custom(AnyView(view)))
    }
}

// MARK: - Spotlight

/// The page steps back around the card whose menu is open.
struct CardSpotlight: View {
    let assetID: UUID

    var body: some View {
        GeometryReader { proxy in
            let page = proxy.frame(in: .global)
            // `.global` follows the interface size (⌘+ / ⌘−), this view doesn't.
            let scale = page.width / max(proxy.size.width, 1)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: proxy.size))
                if let card = CardFrameTracker.frames[assetID] {
                    let hole = CGRect(x: (card.minX - page.minX) / scale, y: (card.minY - page.minY) / scale,
                                      width: card.width / scale, height: card.height / scale)
                    path.addRoundedRect(in: hole, cornerSize: CGSize(width: CardStyle.radius, height: CardStyle.radius))
                }
            }
            .fill(MagpieTheme.scrim, style: FillStyle(eoFill: true))
        }
        .allowsHitTesting(false)
    }
}

private enum MenuMetrics {
    static let row: CGFloat = 30
    static let tallRow: CGFloat = 44
    static let padding: CGFloat = 5
    static let submenuGap: CGFloat = 6
    static let thumb: CGFloat = 20
}

// MARK: - Menu panel

/// The menu panel. A submenu row opens its entries in a second panel beside
/// this one.
struct MagpieMenu: View {
    let entries: [MenuEntry]
    /// Narrowest a panel gets; it grows to fit its longest row.
    static let width: CGFloat = 232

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

    var body: some View {
        VStack(spacing: 0) {
            ForEach(entries) { entry in
                switch entry.kind {
                case .divider:
                    Rectangle()
                        .fill(MagpieTheme.floatingDivider)
                        .frame(height: 1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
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
                            FlyoutLayout(onLeft: submenuOnLeft, gap: MenuMetrics.padding + MenuMetrics.submenuGap) {
                                MagpieMenu(entries: children, onDismiss: onDismiss)
                            }
                            .transition(.opacity)
                        }
                    }
                    .zIndex(openSubmenu == entry.id ? 1 : 0)
                }
            }
        }
        .frame(minWidth: Self.width - 2 * MenuMetrics.padding)
        .padding(MenuMetrics.padding)
        .fixedSize()
        .floatingSurface(RoundedRectangle(cornerRadius: FloatingMetrics.menuRadius, style: .continuous))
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
        // The fly-out's own padding sits above its first row.
        menu.place(at: CGPoint(x: x, y: bounds.minY - MenuMetrics.padding), proposal: ProposedViewSize(size))
    }
}

/// The look of one menu row: optional round picture, title, faint detail text,
/// check mark or submenu chevron.
struct MenuRowLabel: View {
    let entry: MenuEntry
    let isHighlighted: Bool
    let showsChevron: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let cover = entry.cover {
                PlaceThumb(cover: cover, size: MenuMetrics.thumb)
            }
            if let target = entry.export { ExportTargetIcon(target: target, size: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                if let target = entry.export {
                    Text(target.detail)
                        .font(.system(size: FloatingMetrics.captionText))
                        .foregroundStyle(MagpieTheme.floatingMuted)
                }
            }
            .lineLimit(1)
            .fixedSize()
            Spacer(minLength: 16)
            if let detail = entry.detail {
                Text(detail)
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .lineLimit(1)
                    .fixedSize()
            }
            if entry.isChecked {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .medium))
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .medium))
            }
        }
        .font(.system(size: FloatingMetrics.menuText))
        .foregroundStyle(entry.isDestructive ? MagpieTheme.destructive : MagpieTheme.floatingInk)
        .padding(.horizontal, 10)
        .frame(height: entry.export == nil ? MenuMetrics.row : MenuMetrics.tallRow)
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: FloatingMetrics.rowRadius, style: .continuous)
                    .fill(MagpieTheme.floatingHighlight)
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

    var body: some View {
        if isEditing {
            TextField("Collection name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: FloatingMetrics.menuText))
                .foregroundStyle(MagpieTheme.floatingInk)
                .focused($focused)
                .onSubmit {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onCreate(trimmed) }
                    isEditing = false
                    name = ""
                }
                .onExitCommand { isEditing = false }
                .padding(.horizontal, 10)
                .frame(height: MenuMetrics.row)
                .background(
                    RoundedRectangle(cornerRadius: FloatingMetrics.rowRadius, style: .continuous)
                        .fill(MagpieTheme.floatingHighlight)
                )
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

/// The menu of the bottom menu's "+".
struct AddMenuView: View {
    let onDismiss: () -> Void
    let onImport: () -> Void
    let onWebLink: () -> Void
    let onPaste: () -> Void

    var body: some View {
        let entries: [MenuEntry] = [
            .action("Import files…", detail: "Images, video", onImport),
            .action("Web link…", onWebLink),
            .action("Paste", detail: "⌘V", onPaste),
        ]
        return MagpieMenu(entries: entries, onDismiss: onDismiss)
    }
}

// MARK: - Asset right-click menu

struct AssetContextMenuView: View {
    let asset: AssetItem
    let collections: [CollectionCover]
    let onToggleCollection: (String) -> Void
    let onRemoveFromAll: () -> Void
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
    /// Inside a collection: takes the save out of it.
    let onRemove: (() -> Void)?
    /// A link without a picture.
    let onRetryScreenshot: (() -> Void)?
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
        if let onRetryScreenshot { list.append(.action("Take screenshot again", onRetryScreenshot)) }
        if !asset.prompt.isEmpty { list.append(.action("Copy prompt", onCopyPrompt)) }
        if let onCopyImage { list.append(.action("Copy image", detail: "⌘C", onCopyImage)) }
        list.append(.submenu("Add to collection", collectionEntries))
        if let onRemove { list.append(.action("Remove from this collection", detail: "⌫", onRemove)) }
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
        MenuEntry.collections(of: asset, in: collections, onToggle: onToggleCollection, onRemoveFromAll: onRemoveFromAll,
                              onCreate: onCreateCollection, onDismiss: onDismiss)
    }
}

extension MenuEntry {
    /// Every collection with a check on those `isMember` says, then "New
    /// collection…". The one list for a card, a selection and the inspector.
    static func collections(
        _ collections: [CollectionCover],
        isMember: (String) -> Bool,
        dismisses: Bool,
        onToggle: @escaping (String) -> Void,
        onCreate: @escaping (String) -> Void
    ) -> [MenuEntry] {
        var list: [MenuEntry] = collections.map { collection in
            .action(collection.name, cover: collection, checked: isMember(collection.name), dismisses: dismisses) {
                onToggle(collection.name)
            }
        }
        if !collections.isEmpty { list.append(.divider("collections")) }
        list.append(.custom("new", NewCollectionMenuField(onCreate: onCreate)))
        return list
    }

    static func collections(
        of asset: AssetItem,
        in collections: [CollectionCover],
        onToggle: @escaping (String) -> Void,
        onRemoveFromAll: @escaping () -> Void,
        onCreate: @escaping (String) -> Void,
        onDismiss: @escaping () -> Void
    ) -> [MenuEntry] {
        var list = Self.collections(
            collections, isMember: { asset.inCollection($0) }, dismisses: false,
            onToggle: onToggle,
            onCreate: { name in
                onCreate(name)
                if !asset.inCollection(name) { onToggle(name) }
                onDismiss()
            }
        )
        if !asset.collectionNames.isEmpty {
            list.append(.action("Remove from all", onRemoveFromAll))
        }
        return list
    }
}

// MARK: - Menu for several selected cards

/// Entries for a selection of several cards. `collectionsOnly` = just the
/// collection list (the bottom bar's "Add to Collection").
struct SelectionMenuView: View {
    let assets: [AssetItem]
    let collections: [CollectionCover]
    let isTrash: Bool
    let collectionsOnly: Bool
    var submenuOnLeft = false
    let onCopy: () -> Void
    /// Adds every card to the collection, or removes them if all are in it.
    let onToggleCollection: (String) -> Void
    let onNewCollection: (String) -> Void
    /// Inside a collection: takes the saves out of it.
    let onRemove: (() -> Void)?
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
                .action("Restore \(savesLabel(assets.count))", onRestore),
                .divider("1"),
                .action("Delete permanently", detail: "⌘⌫", destructive: true, onTrash),
            ]
        }
        var list: [MenuEntry] = [
            .action("Copy \(savesLabel(assets.count))", detail: "⌘C", onCopy),
            .submenu("Add to collection", collectionEntries),
        ]
        if let onRemove { list.append(.action("Remove from this collection", detail: "⌫", onRemove)) }
        return list + [
            .divider("1"),
            .action("Move to Trash", detail: "⌘⌫", destructive: true, onTrash),
        ]
    }

    private var collectionEntries: [MenuEntry] {
        MenuEntry.collections(
            collections, isMember: { name in assets.allSatisfy { $0.inCollection(name) } }, dismisses: true,
            onToggle: onToggleCollection,
            onCreate: { name in
                onNewCollection(name)
                onDismiss()
            }
        )
    }
}
