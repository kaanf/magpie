//
//  BoardView.swift
//  Magpie
//
//  Root screen of a single board: top bar (back + editable title), the canvas,
//  the left tool palette and the right Library panel. Images can be added from
//  the library and moved/resized on the canvas — see SPACE_BOARD_SPEC.md §9.
//

import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

struct BoardView: View {
    @Bindable var board: Board
    /// False while the board is still opening: only the empty canvas shows.
    let showsContent: Bool
    /// The window inspector's Library panel (macOS's toolbar mode) — owned by
    /// the gallery, kept in step with `vm.showLibraryPanel`.
    @Binding var libraryOpen: Bool
    var panelBridge: BoardPanelBridge?
    let onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query private var allAssets: [AssetItem]
    @FocusState private var isTitleFocused: Bool
    @State private var vm: BoardViewModel
    @State private var keyMonitor: Any?
    @State private var shareAnchor: NSView?

    init(board: Board, showsContent: Bool = true, libraryOpen: Binding<Bool> = .constant(false), panelBridge: BoardPanelBridge? = nil, onClose: @escaping () -> Void) {
        self._board = Bindable(board)
        self.showsContent = showsContent
        self._libraryOpen = libraryOpen
        self.panelBridge = panelBridge
        self.onClose = onClose
        self._vm = State(initialValue: BoardViewModel(board: board))
    }

    // Live assets, used both to resolve image items and to feed the Library panel.
    private var liveAssets: [AssetItem] {
        allAssets.filter { !$0.isDeleted && $0.isShownInApp }
    }
    /// Only the assets this board actually shows. This view re-renders on every
    /// pan/zoom frame while an item is selected (the selection toolbar tracks the
    /// camera), so it must not build a dictionary of the whole library each time.
    private var assetByID: [UUID: AssetItem] {
        let needed = Set(board.items.compactMap(\.assetID))
        guard !needed.isEmpty else { return [:] }
        var map: [UUID: AssetItem] = [:]
        map.reserveCapacity(needed.count)
        for asset in allAssets where !asset.isDeleted && needed.contains(asset.id) {
            if map[asset.id] == nil { map[asset.id] = asset }
        }
        return map
    }
    private var imageAssets: [AssetItem] {
        liveAssets.filter { !$0.isTrash && ($0.assetType == .image || $0.assetType == .gif) }
    }

    private var selectedItem: BoardItem? {
        guard let id = vm.selectedItemID else { return nil }
        return board.items.first { $0.id == id }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The canvas (dot grid + pan/zoom + items). Fills the whole screen.
            BoardCanvasView(
                board: board,
                vm: vm,
                assetByID: assetByID,
                showsItems: showsContent,
                onItemInteractionBegan: { pushUndo() },
                onBackgroundTap: { handleCanvasTap(at: $0) }
            )
            // Runs under the toolbar; in macOS's toolbar mode not under the
            // Library inspector column (it reports that as safe area), so the
            // zoom control stays beside the panel.
            .ignoresSafeArea(edges: NativeToolbarExperiment.isOn ? .top : .all)

            // Text/note formatting bar (top center) while a textual item is selected.
            if let item = selectedItem, item.kind == .note || item.kind == .text {
                BoardTextToolbar(item: item, onBeginChange: { pushUndo() })
                    // Just below the toolbar band.
                    .padding(.top, WindowChrome.bandHeight + 14)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            // Floating action bar above the selected element.
            if let item = selectedItem {
                BoardSelectionToolbar(
                    item: item,
                    onBeginChange: { pushUndo() },
                    onDuplicate: duplicateSelected,
                    onCopy: copySelected,
                    onBringForward: bringSelectedForward,
                    onSendBackward: sendSelectedBackward,
                    onToggleLock: toggleSelectedLock,
                    onDelete: deleteSelected
                )
                .position(selectionToolbarPosition(for: item))
            }

            // Top bar floats over the canvas.
            VStack(spacing: 0) {
                topBar
                Spacer()
            }

            if showsContent {
                // Left tool palette, centred on the canvas below the band.
                BoardToolbar(vm: vm, onUndo: undo, onRedo: redo)
                    .padding(.leading, 18)
                    .padding(.top, WindowChrome.bandHeight)
                    .frame(maxHeight: .infinity, alignment: .center)

                // Minimap (bottom-left): every item in miniature + the viewport.
                BoardMinimap(board: board, vm: vm, assetByID: assetByID)
                    .padding(.leading, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .overlay(alignment: .trailing) {
            if vm.showLibraryPanel && !NativeToolbarExperiment.isOn {
                BoardLibraryPanel(
                    assets: imageAssets,
                    onAdd: { addImages($0) },
                    onClose: { vm.showLibraryPanel = false }
                )
                .frame(maxHeight: .infinity)
                .ignoresSafeArea()
                .transition(.move(edge: .trailing))
            }
        }
        .onChange(of: vm.showLibraryPanel) { _, open in
            if libraryOpen != open { libraryOpen = open }
        }
        .onChange(of: libraryOpen) { _, open in
            if vm.showLibraryPanel != open { vm.showLibraryPanel = open }
        }
        .background(KeyEventDismiss { close() })
        .animation(MagpieTheme.uiMotion, value: vm.showLibraryPanel)
        .onAppear {
            pruneDanglingItems()
            installKeyMonitor()
            panelBridge?.add = { addImages($0) }
            #if DEBUG
            // Screenshot hook: open the Library panel (`-debugBoardLibrary YES`).
            if UserDefaults.standard.bool(forKey: "debugBoardLibrary") {
                DispatchQueue.main.async { vm.showLibraryPanel = true }
            }
            #endif
        }
        // Edit → Undo / Redo in the menu bar (the keys come through the monitor).
        .onReceive(NotificationCenter.default.publisher(for: .magpieCommand)) { note in
            switch note.object as? LibraryCommand {
            case .undo: undo()
            case .redo: redo()
            default: break
            }
        }
        .onDisappear { removeKeyMonitor() }
    }

    // MARK: - Keyboard shortcuts

    /// A local key monitor handles board shortcuts. It deliberately ignores keys
    /// while a text field is editing, so typing in notes / titles still works.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let responder = event.window?.firstResponder
            if responder is NSTextView || responder is NSText {
                return event // a text field is focused — don't steal keys
            }

            let hasCommand = event.modifierFlags.contains(.command)
            let hasShift = event.modifierFlags.contains(.shift)
            let noModifiers = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

            // Undo / redo
            if hasCommand && key == "z" {
                if hasShift { redo() } else { undo() }
                return nil
            }

            // Delete selected
            if event.keyCode == 51 || event.keyCode == 117 {
                if vm.selectedItemID != nil {
                    deleteSelected()
                    return nil
                }
                return event
            }

            // Tool shortcuts (no modifiers)
            if noModifiers {
                switch key {
                case "v": vm.tool = .select; return nil
                case "r": vm.tool = .addShape(.rectangle); return nil
                case "e": vm.tool = .addShape(.ellipse); return nil
                case "y": vm.tool = .addShape(.triangle); return nil
                case "l": vm.tool = .addShape(.line); return nil
                case "a": vm.tool = .addShape(.arrow); return nil
                case "b": vm.tool = .addShape(.elbowArrow); return nil
                default: break
                }
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func close() {
        vm.persist(to: board)
        onClose()
    }

    // MARK: - Items

    /// Drop the chosen library images onto the canvas near the viewport center,
    /// cascaded slightly so they don't land exactly on top of each other.
    private func addImages(_ assets: [AssetItem]) {
        guard !assets.isEmpty else { return }
        let center = vm.viewportCenterInCanvas()
        let baseZ = board.items.map { $0.zIndex }.max() ?? 0

        for (index, asset) in assets.enumerated() {
            let width: Double = 240
            let ar = asset.aspectRatio > 0 ? Double(asset.aspectRatio) : 1
            let height = width / ar
            let shift = Double(index) * 28
            let item = BoardItem(
                kind: .image,
                x: Double(center.x) - width / 2 + shift,
                y: Double(center.y) - height / 2 + shift,
                width: width,
                height: height,
                zIndex: baseZ + 1 + index,
                assetID: asset.id
            )
            modelContext.insert(item)
            item.board = board
        }

        vm.showLibraryPanel = false
        vm.tool = .select
    }

    /// Create a note or text item where the user clicked (with the add tool).
    private func handleCanvasTap(at screenPoint: CGPoint) {
        let kind: BoardItemKind = vm.tool == .addText ? .text : .note
        pushUndo()
        let zoom = vm.zoom
        let pan = vm.pan
        let cx = Double((screenPoint.x - pan.width) / zoom)
        let cy = Double((screenPoint.y - pan.height) / zoom)
        let width: Double = kind == .note ? 170 : 200
        let height: Double = kind == .note ? 140 : 60
        let baseZ = board.items.map { $0.zIndex }.max() ?? 0

        let item = BoardItem(
            kind: kind,
            x: cx - width / 2,
            y: cy - height / 2,
            width: width,
            height: height,
            zIndex: baseZ + 1,
            text: "",
            fillColorHex: kind == .note ? BoardPalette.defaultNoteFill : nil
        )
        item.fontSize = kind == .note ? 16 : 20
        // Plain text stores no color: it follows the theme (BoardPalette.ink).
        item.textColorHex = kind == .note ? BoardPalette.defaultNoteText : nil
        item.textAlignRaw = TextAlign.leading.rawValue
        modelContext.insert(item)
        item.board = board

        vm.selectedItemID = item.id
        vm.editingItemID = item.id
        vm.tool = .select
    }

    // MARK: - Export

    /// Render the whole board (all items, with padding) to a PNG and save it via
    /// a save panel. No grid, no toolbars (spec §10).
    private func exportPNG() {
        guard let png = renderPNG() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = exportFileName
        if panel.runModal() == .OK, let url = panel.url {
            try? png.write(to: url)
        }
    }

    private var exportFileName: String {
        (board.title.isEmpty ? "board" : board.title) + ".png"
    }

    /// Share the board as a PNG through the system share menu, shown from the
    /// toolbar's Share button.
    private func share() {
        guard let png = renderPNG(), let anchor = shareAnchor else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MagpieShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(exportFileName.replacingOccurrences(of: "/", with: "-"))
        guard (try? png.write(to: url)) != nil else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    /// The whole board (every item, padded) rendered to PNG data.
    private func renderPNG() -> Data? {
        let items = board.items
        guard !items.isEmpty else { return nil }

        let padding: CGFloat = 50

        // Compute the axis-aligned bounding box of every item accounting for
        // rotation — a rotated rect's extent is wider/taller than its raw w/h.
        var globalMinX = CGFloat.greatestFiniteMagnitude
        var globalMinY = CGFloat.greatestFiniteMagnitude
        var globalMaxX = -CGFloat.greatestFiniteMagnitude
        var globalMaxY = -CGFloat.greatestFiniteMagnitude

        for item in items {
            let cx = CGFloat(item.x) + CGFloat(item.width) / 2
            let cy = CGFloat(item.y) + CGFloat(item.height) / 2
            let w  = CGFloat(item.width)
            let h  = CGFloat(item.height)
            let θ  = CGFloat(item.rotation) * .pi / 180

            // Half-extents of the rotated rect projected onto the canvas axes.
            let halfW = (abs(w * cos(θ)) + abs(h * sin(θ))) / 2
            let halfH = (abs(w * sin(θ)) + abs(h * cos(θ))) / 2

            globalMinX = min(globalMinX, cx - halfW)
            globalMinY = min(globalMinY, cy - halfH)
            globalMaxX = max(globalMaxX, cx + halfW)
            globalMaxY = max(globalMaxY, cy + halfH)
        }

        let origin = CGPoint(x: globalMinX - padding, y: globalMinY - padding)
        let size = CGSize(
            width:  (globalMaxX - globalMinX) + padding * 2,
            height: (globalMaxY - globalMinY) + padding * 2
        )
        guard size.width > 1, size.height > 1 else { return nil }

        let renderer = ImageRenderer(
            // ImageRenderer draws outside the window, so hand it the current
            // theme explicitly (canvas colour, default ink).
            content: BoardExportView(items: items, assetByID: assetByID, origin: origin, size: size)
                .environment(\.colorScheme, colorScheme)
        )
        renderer.scale = 2 // crisp on retina

        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return png
    }

    /// Owner decision §12.4: if a board image's asset no longer exists in the
    /// library, just remove it from the board (no "unavailable" placeholder).
    private func pruneDanglingItems() {
        for item in board.items where item.kind == .image {
            let resolved = item.assetID.flatMap { assetByID[$0] }
            if resolved == nil {
                modelContext.delete(item)
            }
        }
    }

    // MARK: - Selection actions

    private func selectionToolbarPosition(for item: BoardItem) -> CGPoint {
        let zoom = vm.zoom
        let pan = vm.pan
        let cx = CGFloat(item.x) + CGFloat(item.width) / 2
        let cy = CGFloat(item.y) + CGFloat(item.height) / 2
        // Account for rotation: the toolbar sits below the lowest point of the
        // rotated rect so it tracks the element as it turns (design: under the
        // selection, clear of the rotation knob on top).
        let θ = CGFloat(item.rotation) * .pi / 180
        let halfH = (abs(CGFloat(item.width) * sin(θ)) + abs(CGFloat(item.height) * cos(θ))) / 2
        let centerX = cx * zoom + pan.width
        let topY = (cy - halfH) * zoom + pan.height
        let bottomY = (cy + halfH) * zoom + pan.height
        // Below the item; if that runs off the bottom, flip above it (past
        // the rotation knob, 22 pt over the top edge).
        let below = bottomY + 32
        let limit = vm.viewportSize.height - 40
        let y = below <= limit ? below : max(WindowChrome.bandHeight + 24, topY - 54)
        let maxX = max(150, vm.viewportSize.width - 150)
        let x = min(max(centerX, 150), maxX)
        return CGPoint(x: x, y: y)
    }

    private func duplicateSelected() {
        guard let item = selectedItem else { return }
        pushUndo()
        let baseZ = board.items.map { $0.zIndex }.max() ?? 0
        let copy = BoardItem(
            kind: item.kind,
            x: item.x + 24,
            y: item.y + 24,
            width: item.width,
            height: item.height,
            zIndex: baseZ + 1,
            assetID: item.assetID,
            text: item.text,
            fillColorHex: item.fillColorHex,
            shapeKind: item.shapeKindRaw == nil ? nil : item.shapeKind,
            frameTitle: item.frameTitle
        )
        copy.rotation = item.rotation
        copy.flipH = item.flipH
        copy.flipV = item.flipV
        copy.fontName = item.fontName
        copy.fontSize = item.fontSize
        copy.isBold = item.isBold
        copy.isItalic = item.isItalic
        copy.textAlignRaw = item.textAlignRaw
        copy.textColorHex = item.textColorHex
        modelContext.insert(copy)
        copy.board = board
        vm.selectedItemID = copy.id
    }

    private func copySelected() {
        guard let item = selectedItem, item.kind == .image,
              let aid = item.assetID, let asset = assetByID[aid],
              !asset.relativeFilePath.isEmpty else { return }
        let url = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
        guard let image = NSImage(contentsOf: url) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    private func bringSelectedForward() {
        guard let item = selectedItem else { return }
        pushUndo()
        let maxZ = board.items.map { $0.zIndex }.max() ?? 0
        item.zIndex = maxZ + 1
    }

    private func sendSelectedBackward() {
        guard let item = selectedItem else { return }
        pushUndo()
        let minZ = board.items.map { $0.zIndex }.min() ?? 0
        item.zIndex = minZ - 1
    }

    private func toggleSelectedLock() {
        guard let item = selectedItem else { return }
        pushUndo()
        item.isLocked.toggle()
    }

    private func deleteSelected() {
        guard let item = selectedItem else { return }
        pushUndo()
        modelContext.delete(item)
        vm.selectedItemID = nil
    }

    // MARK: - Undo / redo (snapshot-based, see spec §6.4)

    private func currentSnapshot() -> [BoardItemSnapshot] {
        board.items.map { BoardItemSnapshot($0) }
    }

    private func pushUndo() {
        vm.undoStack.append(currentSnapshot())
        if vm.undoStack.count > BoardViewModel.maxHistory {
            vm.undoStack.removeFirst()
        }
        vm.redoStack.removeAll()
    }

    private func undo() {
        guard let snapshot = vm.undoStack.popLast() else { return }
        vm.redoStack.append(currentSnapshot())
        applySnapshot(snapshot)
    }

    private func redo() {
        guard let snapshot = vm.redoStack.popLast() else { return }
        vm.undoStack.append(currentSnapshot())
        applySnapshot(snapshot)
    }

    /// Reconcile the board's items to match a snapshot: update existing items,
    /// delete extras, and re-create any that were removed.
    private func applySnapshot(_ snapshot: [BoardItemSnapshot]) {
        let byID = Dictionary(board.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let snapshotIDs = Set(snapshot.map { $0.id })

        // Remove items that aren't in the snapshot.
        for item in board.items where !snapshotIDs.contains(item.id) {
            modelContext.delete(item)
        }

        // Update existing items or re-create missing ones.
        for state in snapshot {
            if let item = byID[state.id] {
                state.apply(to: item)
            } else {
                let item = state.makeItem()
                modelContext.insert(item)
                item.board = board
            }
        }

        // Keep selection only if it still exists.
        if let id = vm.selectedItemID, !snapshotIDs.contains(id) {
            vm.selectedItemID = nil
        }
    }

    // MARK: - Top bar

    /// Golden Gate toolbar band (design: Golden Gate × Aqua → 07 Board): the
    /// real traffic lights, a round Aqua back button and the
    /// title on the left; Library · Share as lens buttons and the blue gel
    /// "Export PNG" on the right.
    private var topBar: some View {
        MagpieToolbar(owner: .board) {
            ToolbarIconButton(icon: "chevron.left", help: "Back to boards", action: close)

            ToolbarTitle(subtitle: "\(BoardCard.editedLabel(board.dateModified)) · \(board.items.count) \(board.items.count == 1 ? "item" : "items")") {
                TextField("Untitled board", text: $board.title)
                    .textFieldStyle(.plain)
                    .focused($isTitleFocused)
                    .fixedSize()
                    .frame(minWidth: 60, maxWidth: 320, alignment: .leading)
                    .padding(.horizontal, isTitleFocused ? 4 : 0)
                    .background {
                        if isTitleFocused {
                            AquaFieldBezel(shape: RoundedRectangle(cornerRadius: 4, style: .continuous), focused: true)
                        }
                    }
                    .onChange(of: board.title) { _, _ in
                        board.dateModified = Date()
                    }
            }
        } trailing: {
            // Same as the asset viewer: Share | Save in one capsule, then the
            // panel's round toggle. In macOS's toolbar the toggle lives in the
            // panel's own toolbar section (like the viewer's inspector toggle).
            HStack(spacing: ToolbarMetrics.groupSpacing) {
                ToolbarSegments {
                    ToolbarSegment(icon: "square.and.arrow.up", width: 36, help: "Share the board as an image", action: share)
                        .background(SharingAnchor(anchor: $shareAnchor))
                    ToolbarDivider.segment
                    ToolbarSegment(icon: "arrow.down.to.line", width: 36, help: "Export board as PNG", action: exportPNG)
                }
                if !NativeToolbarExperiment.isOn {
                    libraryButton
                }
            }
            // No gel here, so no glow to make room for next to the toggle.
            .padding(.trailing, NativeToolbarExperiment.isOn ? -NativeToolbarExperiment.glowRoom.trailing : 0)
        }
    }
}

extension BoardView {
    fileprivate var libraryButton: some View {
        ToolbarIconButton(icon: "books.vertical", help: "Add images from your library", pressed: vm.showLibraryPanel) {
            vm.tool = .select
            vm.showShapeFlyout = false
            vm.showLibraryPanel.toggle()
        }
    }
}

/// Reports the NSView behind a SwiftUI button so an `NSSharingServicePicker`
/// can be shown from it.
private struct SharingAnchor: NSViewRepresentable {
    @Binding var anchor: NSView?
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { anchor = view }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Tiny helper so Esc closes the board (matches the viewer's Esc-to-close).
private struct KeyEventDismiss: NSViewRepresentable {
    var onEsc: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = KeyView()
        view.onEsc = onEsc
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? KeyView)?.onEsc = onEsc
    }

    private final class KeyView: NSView {
        var onEsc: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { // Esc
                onEsc?()
            } else {
                super.keyDown(with: event)
            }
        }
    }
}
