//
//  LibrarySelection.swift
//  Magpie
//
//  Which cards of the library / collection grid are selected, and everything
//  the keyboard does with them: arrow keys, ⇧/⌘-click, Quick Look, undo.
//
//  A plain click still opens a card. The selection is a separate object (not
//  state on the gallery) so that changing it re-renders only the grid's canvas
//  and the bottom bar, never the whole gallery.
//

import AppKit
import Quartz
import SwiftUI

@Observable
final class LibrarySelection {
    private(set) var ids: Set<UUID> = []

    /// The card the arrow keys move from (last one clicked or reached).
    @ObservationIgnored private(set) var focus: UUID?
    /// Where a ⇧-click range starts.
    @ObservationIgnored private var anchor: UUID?
    /// The grid on screen: its card frames and the view that draws them.
    @ObservationIgnored private(set) var layout: VirtualMasonryLayout = .empty
    @ObservationIgnored weak var canvas: CardCanvasView?

    var isEmpty: Bool { ids.isEmpty }

    // MARK: Changing it

    func select(_ id: UUID) {
        focus = id
        anchor = id
        if ids != [id] { ids = [id] }
    }

    func clear() {
        focus = nil
        anchor = nil
        if !ids.isEmpty { ids = [] }
    }

    func selectAll() {
        ids = Set(layout.indexByID.keys)
        focus = focus ?? layout.items.first?.id
        anchor = anchor ?? focus
    }

    /// ⌘-click adds or removes one card, ⇧-click selects everything between
    /// the last clicked card and this one (in list order).
    func click(_ id: UUID, flags: NSEvent.ModifierFlags) {
        if flags.contains(.shift), let start = (anchor ?? focus).flatMap({ layout.indexByID[$0] }),
           let end = layout.indexByID[id] {
            ids.formUnion(layout.items[min(start, end)...max(start, end)].map(\.id))
            focus = id
        } else if ids.contains(id) {
            ids.remove(id)
            focus = ids.isEmpty ? nil : id
            anchor = focus
        } else {
            ids.insert(id)
            focus = id
            anchor = id
        }
    }

    /// The grid laid out a new list: cards no longer in it are not selected.
    func layoutChanged(_ new: VirtualMasonryLayout) {
        layout = new
        let kept = ids.filter { new.indexByID[$0] != nil }
        if kept.count != ids.count { ids = kept }
        if let id = focus, new.indexByID[id] == nil { focus = nil }
        if let id = anchor, new.indexByID[id] == nil { anchor = focus }
    }

    // MARK: Arrow keys

    enum Direction { case left, right, up, down }

    /// Moves to the next card in `direction`; `extend` (⇧) keeps the others.
    func move(_ direction: Direction, extend: Bool) {
        guard !layout.items.isEmpty else { return }
        let current = focus.flatMap { layout.indexByID[$0] }
        // Nothing selected yet: start at the first card on screen.
        let next = current.map { neighbor(of: $0, direction) ?? $0 } ?? firstOnScreen
        let id = layout.items[next].id
        if extend, !ids.isEmpty {
            ids.insert(id)
            focus = id
        } else {
            select(id)
        }
        canvas?.reveal(layout.frames[next])
    }

    private var firstOnScreen: Int {
        guard let visible = canvas?.visibleRect, visible.height > 0 else { return 0 }
        return layout.indices(from: visible.minY, to: visible.maxY)
            .first { layout.frames[$0].midY >= visible.minY } ?? 0
    }

    /// Up / down follow the column; left / right go to the card beside this
    /// one, at the height of its middle. nil at the edge of the grid.
    private func neighbor(of index: Int, _ direction: Direction) -> Int? {
        let frame = layout.frames[index]
        let step = layout.columnWidth + layout.spacing
        switch direction {
        case .up, .down:
            guard let column = layout.columnIndices.first(where: { $0.contains(index) }),
                  let row = column.firstIndex(of: index) else { return nil }
            let next = direction == .up ? row - 1 : row + 1
            return column.indices.contains(next) ? column[next] : nil
        case .left, .right:
            let x = direction == .left ? frame.midX - step : frame.midX + step
            guard x > 0, x < step * CGFloat(layout.columnCount) else { return nil }
            return layout.index(near: CGPoint(x: x, y: frame.midY))
        }
    }

    /// The card to select once `id` is gone: the next in the list, else the
    /// one before it.
    func successor(of id: UUID) -> UUID? {
        guard let index = layout.indexByID[id] else { return nil }
        if index + 1 < layout.items.count { return layout.items[index + 1].id }
        return index > 0 ? layout.items[index - 1].id : nil
    }
}

// MARK: - Keyboard

/// Key presses of the library window (and of its Quick Look panel), read
/// before menus and buttons see them. The handler returns true for a key it used.
final class LibraryKeyMonitor {
    /// Lies in the library's window. Not the grid's canvas: a page of collections
    /// or an empty one has none, and Esc was dead there.
    let anchor = NSView()
    var handler: ((NSEvent) -> Bool)?
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = event.window,
                  window is QLPreviewPanel || window === self.anchor.window else { return event }
            return self.handler?(event) == true ? nil : event
        }
    }

    func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Installs a `LibraryKeyMonitor`; the handler is refreshed on every render so
/// it never runs on an old copy of the gallery.
struct LibraryKeys: View {
    let handler: (NSEvent) -> Bool
    @State private var monitor = LibraryKeyMonitor()

    var body: some View {
        let _ = (monitor.handler = handler)
        Anchor(view: monitor.anchor)
            .frame(width: 0, height: 0)
            .onAppear { monitor.install() }
            .onDisappear { monitor.remove() }
    }

    private struct Anchor: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }
}

// MARK: - Quick Look

/// Space: macOS's own preview panel for the selected cards. The panel asks the
/// focused view who controls it, so the grid's canvas takes the keyboard while
/// the panel is open (`CardCanvasView.acceptsPreviewPanelControl`).
final class LibraryQuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = LibraryQuickLook()

    private final class Item: NSObject, QLPreviewItem {
        let id: UUID
        let previewItemURL: URL?
        let previewItemTitle: String?

        init(asset: AssetItem) {
            id = asset.id
            previewItemURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
            previewItemTitle = asset.title
        }
    }

    private var items: [Item] = []
    private weak var canvas: CardCanvasView?

    var isOpen: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    func open(_ assets: [AssetItem], from canvas: CardCanvasView?) {
        setItems(assets)
        guard !items.isEmpty, let canvas, let window = canvas.window, let panel = QLPreviewPanel.shared() else { return }
        self.canvas = canvas
        canvas.controlsPreviewPanel = true
        window.makeFirstResponder(canvas)
        panel.makeKeyAndOrderFront(nil)
    }

    /// The selection moved while the panel is open.
    func show(_ assets: [AssetItem]) {
        guard isOpen else { return }
        setItems(assets)
        if items.isEmpty { close() } else { QLPreviewPanel.shared().reloadData() }
    }

    func close() {
        guard isOpen else { return }
        QLPreviewPanel.shared().orderOut(nil)
    }

    private func setItems(_ assets: [AssetItem]) {
        items = assets.filter { !$0.relativeFilePath.isEmpty }.map(Item.init)
    }

    func begin(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    func end(_ panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
        // Give the keyboard back, so the canvas is not left focused.
        if let canvas {
            canvas.controlsPreviewPanel = false
            if canvas.window?.firstResponder === canvas { canvas.window?.makeFirstResponder(nil) }
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        items.indices.contains(index) ? items[index] : nil
    }

    /// The panel grows out of the card and shrinks back into it.
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let item = item as? Item else { return .zero }
        return canvas?.screenFrame(of: item.id) ?? .zero
    }
}

// MARK: - Undo

/// ⌘Z for the library, plus the short notice that offers it.
@Observable
final class LibraryUndo {
    struct Notice: Equatable {
        let id = UUID()
        let text: String
        let canUndo: Bool
        /// Something went to the trash: the notice also offers to show it there.
        let isTrashing: Bool
    }

    private struct Step {
        /// As the Edit menu names it: "Undo Move to Trash".
        let action: String
        let text: String
        let isTrashing: Bool
        let undo: () -> Void
        let redo: (() -> Void)?
    }

    private(set) var notice: Notice?
    private var done: [Step] = []
    private var undone: [Step] = []
    @ObservationIgnored private var hide: Task<Void, Never>?

    var canUndo: Bool { !done.isEmpty }
    /// What ⌘Z and ⇧⌘Z would act on; nil for nothing.
    var undoAction: String? { done.last?.action }
    var redoAction: String? { undone.last?.action }

    /// Shows `text`; with `undo`, also remembers how to take the change back and make it again.
    func note(_ text: String, action: String = "", isTrashing: Bool = false, undo: (() -> Void)? = nil, redo: (() -> Void)? = nil) {
        if let undo {
            done.append(Step(action: action, text: text, isTrashing: isTrashing, undo: undo, redo: redo))
            if done.count > 50 { done.removeFirst() }
            // What was undone came before this change.
            undone = []
        }
        show(text, canUndo: undo != nil, isTrashing: isTrashing)
    }

    func undoLast() {
        guard let step = done.popLast() else { return }
        // Earlier steps can't be made again over one that can't.
        if step.redo == nil { undone = [] } else { undone.append(step) }
        hide?.cancel()
        step.undo()
        show(nil)
    }

    func redoLast() {
        guard let step = undone.popLast() else { return }
        done.append(step)
        step.redo?()
        show(step.text, canUndo: true, isTrashing: step.isTrashing)
    }

    /// Takes the notice away; ⌘Z still works.
    func hideNotice() {
        hide?.cancel()
        show(nil)
    }

    func reset() {
        done = []
        undone = []
        hide?.cancel()
        notice = nil
    }

    private func show(_ text: String, canUndo: Bool, isTrashing: Bool) {
        show(Notice(text: text, canUndo: canUndo, isTrashing: isTrashing))
        hide?.cancel()
        hide = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(canUndo ? 5 : 2))
            if !Task.isCancelled { self?.show(nil) }
        }
    }

    private func show(_ new: Notice?) {
        withAnimation(MagpieTheme.uiMotion) { notice = new }
    }
}
