//
//  BoardCanvasView.swift
//  Magpie
//
//  The board canvas: a dot grid that pans and zooms with the camera, plus the
//  zoom controls in the bottom-right. Phase 2 ships an empty, navigable canvas;
//  items and toolbars arrive in later phases (see SPACE_BOARD_SPEC.md §9).
//

import SwiftUI
import SwiftData
import AppKit

struct BoardCanvasView: View {
    @Bindable var board: Board
    @Bindable var vm: BoardViewModel
    let assetByID: [UUID: AssetItem]
    let showsItems: Bool
    let onItemInteractionBegan: () -> Void
    let onBackgroundTap: (CGPoint) -> Void   // screen point of a tap on empty canvas

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    // Gesture baselines (captured on gesture start).
    @State private var panStart: CGSize?
    @State private var zoomStart: CGFloat?
    @State private var scrollMonitor: Any?
    @State private var viewSize: CGSize = .zero

    // Rubber-band shape being drawn (shape tools).
    @State private var draftItem: BoardItem?
    @State private var draftStart: CGPoint = .zero

    private let baseGridSpacing: CGFloat = 22

    var body: some View {
        GeometryReader { geo in
            canvasBody(geo: geo)
        }
    }

    // Reading vm.zoom / vm.pan here (during body evaluation) registers them as
    // dependencies, so the Canvas redraws whenever the camera moves.
    private func canvasBody(geo: GeometryProxy) -> some View {
        let zoom = vm.zoom
        let pan = vm.pan

        return ZStack {
            // Canvas backdrop (paper in light, graphite in dark) with a dot
            // grid that tracks the camera.
            Canvas { context, size in
                drawDotGrid(context: context, size: size, zoom: zoom, pan: pan)
            }
            .background(MagpieTheme.viewerBackground)
            .contentShape(Rectangle())
            .gesture(backgroundDragGesture)
            .gesture(magnifyGesture)
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        switch vm.tool {
                        case .addNote, .addText:
                            onBackgroundTap(value.location)
                        default:
                            vm.selectedItemID = nil
                            vm.editingItemID = nil
                        }
                    }
            )

            // Item layer — each item computes its own screen rect from the camera.
            if showsItems {
                ZStack {
                    ForEach(board.items.sorted { $0.zIndex < $1.zIndex }, id: \.id) { item in
                        BoardItemView(
                            item: item,
                            asset: item.assetID.flatMap { assetByID[$0] },
                            zoom: zoom,
                            pan: pan,
                            isSelected: vm.selectedItemID == item.id,
                            isInteractive: vm.tool == .select,
                            isEditing: vm.editingItemID == item.id,
                            onSelect: { vm.selectedItemID = item.id },
                            onBeginInteraction: onItemInteractionBegan,
                            onBeginEditing: {
                                vm.selectedItemID = item.id
                                vm.editingItemID = item.id
                            },
                            onEndEditing: {
                                if vm.editingItemID == item.id { vm.editingItemID = nil }
                            },
                            onCommit: {}
                        )
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(MagpieTheme.uiMotion, value: board.items.count)
        .onAppear {
            viewSize = geo.size
            vm.viewportSize = geo.size
            installScrollMonitor()
        }
        .onChange(of: geo.size) { _, newValue in
            viewSize = newValue
            vm.viewportSize = newValue
        }
        .onDisappear {
            removeScrollMonitor()
            vm.persist(to: board)
        }
        .overlay(alignment: .bottomTrailing) {
            zoomControls
                .padding(.trailing, 20)
                .padding(.bottom, 24)
        }
    }

    // MARK: - Dot grid

    private func drawDotGrid(context: GraphicsContext, size: CGSize, zoom: CGFloat, pan: CGSize) {
        let spacing = baseGridSpacing * zoom
        guard spacing >= 6 else { return } // too dense to be useful — skip

        let radius: CGFloat = max(0.8, 1.1 * min(zoom, 1.4))
        // One cell of the grid as a small bitmap, repeated by the GPU. Filling
        // each dot on its own meant up to ~20 000 fills per frame zoomed out
        // (and one big path of all dots was slower still).
        guard let tile = DotTile.image(spacing: spacing, radius: radius, displayScale: displayScale, white: colorScheme == .dark) else { return }
        // The dot sits in the middle of its cell.
        let origin = CGPoint(
            x: pan.width.truncatingRemainder(dividingBy: spacing) - spacing / 2,
            y: pan.height.truncatingRemainder(dividingBy: spacing) - spacing / 2
        )
        var layer = context
        layer.opacity = colorScheme == .dark ? 0.10 : 0.13
        layer.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .tiledImage(
                Image(decorative: tile, scale: 1),
                origin: origin,
                scale: spacing / CGFloat(tile.width)
            )
        )
    }

    // MARK: - Gestures

    /// Screen point → canvas point using the current camera.
    private func canvasPoint(_ screen: CGPoint) -> CGPoint {
        CGPoint(
            x: (screen.x - vm.pan.width) / vm.zoom,
            y: (screen.y - vm.pan.height) / vm.zoom
        )
    }

    /// One drag on empty canvas: pans, or rubber-band-draws a shape when a
    /// shape tool is active.
    private var backgroundDragGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if vm.tool.createsByDrag {
                    updateDraft(value)
                } else {
                    if panStart == nil { panStart = vm.pan }
                    let base = panStart ?? vm.pan
                    vm.pan = CGSize(
                        width: base.width + value.translation.width,
                        height: base.height + value.translation.height
                    )
                }
            }
            .onEnded { _ in
                if vm.tool.createsByDrag {
                    finishDraft()
                } else {
                    panStart = nil
                    vm.persist(to: board)
                }
            }
    }

    private func updateDraft(_ value: DragGesture.Value) {
        if draftItem == nil {
            onItemInteractionBegan() // undo snapshot before adding
            draftStart = canvasPoint(value.startLocation)
            let item = makeDraftItem(at: draftStart)
            guard let item else { return }
            modelContext.insert(item)
            item.board = board
            draftItem = item
        }
        let cur = canvasPoint(value.location)
        draftItem?.x = Double(min(draftStart.x, cur.x))
        draftItem?.y = Double(min(draftStart.y, cur.y))
        draftItem?.width = Double(max(1, abs(cur.x - draftStart.x)))
        draftItem?.height = Double(max(1, abs(cur.y - draftStart.y)))
        // Line/arrow shapes keep the drag direction so the stroke points where
        // the user dragged, not always from the box's top-left to bottom-right.
        if let item = draftItem, item.kind == .shape {
            switch item.shapeKind {
            case .line, .arrow, .elbowArrow:
                item.flipH = cur.x < draftStart.x
                item.flipV = cur.y < draftStart.y
            default:
                break
            }
        }
    }

    /// Build the item being rubber-band-drawn for the current tool.
    private func makeDraftItem(at start: CGPoint) -> BoardItem? {
        switch vm.tool {
        case .addShape(let kind):
            let baseZ = board.items.map { $0.zIndex }.max() ?? 0
            let isStroke = kind == .line || kind == .arrow || kind == .elbowArrow
            let item = BoardItem(
                kind: .shape,
                x: Double(start.x), y: Double(start.y),
                width: 1, height: 1,
                zIndex: baseZ + 1,
                shapeKind: kind
            )
            // Lines/arrows store no color: they follow the theme (BoardPalette.ink).
            item.fillColorHex = isStroke ? nil : BoardPalette.defaultShapeFill
            return item
        case .addFrame:
            // Frames sit behind everything else so they act as containers.
            let minZ = board.items.map { $0.zIndex }.min() ?? 0
            let item = BoardItem(
                kind: .frame,
                x: Double(start.x), y: Double(start.y),
                width: 1, height: 1,
                zIndex: minZ - 1
            )
            item.frameTitle = "Frame"
            return item
        default:
            return nil
        }
    }

    private func finishDraft() {
        if let item = draftItem {
            if item.width < 6 && item.height < 6 {
                modelContext.delete(item) // a click, not a drag — discard
            } else {
                vm.selectedItemID = item.id
            }
            draftItem = nil
        }
        vm.tool = .select
    }

    private var magnifyGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                if zoomStart == nil { zoomStart = vm.zoom }
                let base = zoomStart ?? vm.zoom
                // Anchor pinch zoom at the viewport center (cursor anchoring for
                // pinch isn't exposed by SwiftUI; scroll-zoom uses the cursor).
                let center = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
                let target = vm.clampedZoom(base * scale)
                vm.applyZoom(factor: target / vm.zoom, around: center)
            }
            .onEnded { _ in
                zoomStart = nil
                vm.persist(to: board)
            }
    }

    // MARK: - Scroll wheel (trackpad pan, ⌘-scroll zoom)

    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            // Reading a note: when the cursor is over a note (and not ⌘-zooming),
            // let the wheel event through so the note's own ScrollView can scroll
            // its overflowing text, instead of panning the whole canvas.
            if !event.modifierFlags.contains(.command), isCursorOverNote(event) {
                return event
            }
            if event.modifierFlags.contains(.command) {
                // Zoom toward the cursor.
                let factor = 1 - event.scrollingDeltaY * 0.01
                let anchor = cursorPoint(for: event)
                vm.applyZoom(factor: factor, around: anchor)
            } else {
                vm.pan = CGSize(
                    width: vm.pan.width + event.scrollingDeltaX,
                    height: vm.pan.height + event.scrollingDeltaY
                )
            }
            vm.schedulePersist(to: board)
            return nil // consume so the gallery underneath doesn't also scroll
        }
    }

    private func removeScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    /// True when the scroll cursor is over a note item, so the note's ScrollView
    /// can handle the wheel (read overflowing text) rather than panning. Checks
    /// topmost-first; the canvas fills the window, so screen and canvas-view
    /// coordinates line up with `cursorPoint`.
    private func isCursorOverNote(_ event: NSEvent) -> Bool {
        let point = cursorPoint(for: event)
        let zoom = vm.zoom
        let pan = vm.pan
        for item in board.items.sorted(by: { $0.zIndex > $1.zIndex }) where item.kind == .note {
            let rect = CGRect(
                x: CGFloat(item.x) * zoom + pan.width,
                y: CGFloat(item.y) * zoom + pan.height,
                width: CGFloat(item.width) * zoom,
                height: CGFloat(item.height) * zoom
            )
            if rect.contains(point) { return true }
        }
        return false
    }

    /// Best-effort cursor location in this view's coordinate space (top-left
    /// origin). Falls back to the viewport center if the window isn't found.
    private func cursorPoint(for event: NSEvent) -> CGPoint {
        guard let window = event.window, let contentView = window.contentView else {
            return CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        }
        let inContent = contentView.convert(event.locationInWindow, from: nil)
        // AppKit's content view is bottom-left origin; flip to top-left.
        return CGPoint(x: inContent.x, y: contentView.bounds.height - inContent.y)
    }

    // MARK: - Zoom controls

    /// − 100% + : the toolbar's segmented control (shared kit,
    /// MagpieToolbar.swift). Clicking the percentage resets to 100%.
    private var zoomControls: some View {
        ToolbarSegments {
            ToolbarSegment(icon: "minus", help: "Zoom out") { zoom(by: 0.9) }
            ToolbarDivider.segment
            ToolbarSegment(label: "\(Int((vm.zoom * 100).rounded()))%", width: 58, help: "Reset to 100%") {
                zoom(by: 1.0 / vm.zoom)
            }
            ToolbarDivider.segment
            ToolbarSegment(icon: "plus", help: "Zoom in") { zoom(by: 1.1) }
        }
    }

    private func zoom(by factor: CGFloat) {
        let center = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        vm.applyZoom(factor: factor, around: center)
        vm.persist(to: board)
    }
}

/// One cell of the dot grid: a dot centred in a transparent square, drawn at
/// (nearly) the pixel size it is shown at. The last one is kept, so panning
/// redraws nothing.
private enum DotTile {
    private struct Key: Equatable {
        let side: Int
        let radius: CGFloat
        let white: Bool
    }
    private static var cached: (key: Key, image: CGImage)?

    static func image(spacing: CGFloat, radius: CGFloat, displayScale: CGFloat, white: Bool) -> CGImage? {
        let side = max(1, Int((spacing * displayScale).rounded()))
        let r = radius * CGFloat(side) / spacing
        let key = Key(side: side, radius: r, white: white)
        if let cached, cached.key == key { return cached.image }

        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let center = CGFloat(side) / 2
        context.setFillColor(CGColor(gray: white ? 1 : 0, alpha: 1))
        context.fillEllipse(in: CGRect(x: center - r, y: center - r, width: r * 2, height: r * 2))
        guard let image = context.makeImage() else { return nil }
        cached = (key, image)
        return image
    }
}
