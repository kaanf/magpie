//
//  VirtualMasonryGrid.swift
//  Magpie
//
//  The library's "one table" masonry grid (see VIRTUAL_MASONRY_SPEC.md).
//
//  Instead of one LazyVStack per column, every card's frame is computed up
//  front (`VirtualMasonryLayout`) and only the cards near the viewport are
//  drawn, each placed by offset inside a single canvas. A card keeps the same
//  identity whatever column it lands in, so a column-count change moves cards
//  instead of recreating them.
//

import SwiftUI
import AppKit

// MARK: - Layout (pure geometry)

/// Frames for every card, computed before any view exists.
struct VirtualMasonryLayout {
    struct Key: Equatable {
        var items: Int        // fingerprint of ids + everything that sizes a card
        var columns: Int
        var width: CGFloat    // content width (without side margins)
        var spacing: CGFloat
    }

    let key: Key
    let items: [AssetItem]
    /// Parallel to `items`, in canvas coordinates (origin = top-left of the grid).
    let frames: [CGRect]
    /// Item indices per column, ascending by y.
    let columnIndices: [[Int]]
    let indexByID: [UUID: Int]
    let totalHeight: CGFloat
    let columnWidth: CGFloat
    let spacing: CGFloat

    var columnCount: Int { columnIndices.count }

    static let empty = VirtualMasonryLayout(
        key: Key(items: 0, columns: 0, width: 0, spacing: 0), items: [], frames: [],
        columnIndices: [], indexByID: [:], totalHeight: 0, columnWidth: 0, spacing: 0
    )

    // MARK: Density rules (shared by the gallery and the pinch)

    /// Narrowest column the grid allows; sets the most columns a width fits.
    static let minColumnWidth: CGFloat = 80

    /// Gap between cards in the densest grids.
    private static var densestSpacing: CGFloat { spacing(forColumns: .max) }

    /// Gap between cards (Settings → Appearance): tighter as cards get smaller,
    /// so a dense grid reads as one surface instead of a field of gaps.
    static func spacing(forColumns count: Int) -> CGFloat {
        let full: CGFloat = CardAppearance.shared.spacing
        return count <= 5 ? full : (full * (count <= 7 ? 14 : 10) / 18).rounded()
    }

    /// Most columns that fit `width` (content width, without side margins).
    static func maxColumns(width: CGFloat) -> Int {
        max(1, Int((width + densestSpacing) / (minColumnWidth + densestSpacing)))
    }

    /// Column width for `count` columns at `width`, with that count's gap.
    static func columnWidth(columns count: Int, width: CGFloat) -> CGFloat {
        let n = max(1, count)
        return max(1, (width - CGFloat(n - 1) * spacing(forColumns: n)) / CGFloat(n))
    }

    /// Shortest-column-first placement. The column of each card is chosen
    /// with width-independent units (1 / aspect ratio, as the column grid
    /// does), so a window resize never moves a card to another column; the
    /// real heights only set the y positions.
    /// `ids` and `aspects` (each card's `layoutAspectRatio`) are parallel to
    /// `items` and read by the caller in one pass: every SwiftData property
    /// read inside a body also registers observation, so reading them again
    /// here doubled the cost on a big library (~13 ms at 2,000 assets).
    /// `height` gets the item index and the column width.
    static func make(
        key: Key,
        items: [AssetItem],
        ids: [UUID],
        aspects: [CGFloat],
        spacing: CGFloat,
        height: (Int, CGFloat) -> CGFloat
    ) -> VirtualMasonryLayout {
        let count = max(1, key.columns)
        let colWidth = max(60, (key.width - CGFloat(count - 1) * spacing) / CGFloat(count))
        var columnY = Array(repeating: CGFloat(0), count: count)
        var columnUnits = Array(repeating: CGFloat(0), count: count)
        var columnIndices = Array(repeating: [Int](), count: count)
        var frames: [CGRect] = []
        frames.reserveCapacity(items.count)
        var indexByID: [UUID: Int] = [:]
        indexByID.reserveCapacity(items.count)

        for i in items.indices {
            var col = 0
            for c in 1..<count where columnUnits[c] < columnUnits[col] { col = c }
            columnUnits[col] += 1.0 / max(aspects[i], 0.01)
            let h = max(1, height(i, colWidth).rounded())
            let x = CGFloat(col) * (colWidth + spacing)
            frames.append(CGRect(x: x, y: columnY[col], width: colWidth, height: h))
            columnY[col] += h + spacing
            columnIndices[col].append(i)
            indexByID[ids[i]] = i
        }
        let total = max(0, (columnY.max() ?? 0) - spacing)
        return VirtualMasonryLayout(
            key: key, items: items, frames: frames, columnIndices: columnIndices,
            indexByID: indexByID, totalHeight: total, columnWidth: colWidth, spacing: spacing
        )
    }

    /// Indices of cards intersecting `minY...maxY`, in list order.
    /// Binary search per column: each column is already sorted by y.
    func indices(from minY: CGFloat, to maxY: CGFloat) -> [Int] {
        var out: [Int] = []
        for column in columnIndices {
            var lo = 0, hi = column.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if frames[column[mid]].maxY < minY { lo = mid + 1 } else { hi = mid }
            }
            var j = lo
            while j < column.count, frames[column[j]].minY <= maxY {
                out.append(column[j])
                j += 1
            }
        }
        out.sort()
        return out
    }

    func frame(of id: UUID) -> CGRect? {
        indexByID[id].map { frames[$0] }
    }

    /// The card under a canvas point, or the nearest one in that column.
    func index(near point: CGPoint) -> Int? {
        guard !columnIndices.isEmpty else { return nil }
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let col = min(columnIndices.count - 1,
                      max(0, Int(point.x / max(1, columnWidth + spacing))))
        return columnIndices[col].min { a, b in
            distance(frames[a], point.y) < distance(frames[b], point.y)
        }
    }

    private func distance(_ frame: CGRect, _ y: CGFloat) -> CGFloat {
        y < frame.minY ? frame.minY - y : (y > frame.maxY ? y - frame.maxY : 0)
    }
}

// MARK: - Card heights

/// Height of a library card at a given column width, without building it.
/// Media cards follow their aspect ratio; text cards (skill / MCP / snippet)
/// are measured with the same fonts their views use (`TextAssetCards.swift`).
enum CardHeightMetrics {
    static func height(of asset: AssetItem, width: CGFloat) -> CGFloat {
        switch asset.assetType {
        case .image, .gif, .video:
            return width / max(asset.aspectRatio, 0.01)
        case .webLink:
            return width / 1.6
        case .codeSnippet:
            let lines = SnippetCardContent.previewLines(asset.codeContent ?? "").count
            return codeBlock(lines: lines) + metaRow
        case .mcpServer:
            let info = MCPLaunchInfo(asset: asset)
            let text = info.display.isEmpty ? "—" : info.display
            let lines = lineCount(text, font: mono, width: width - 32, limit: 3)
            return codeBlock(lines: lines) + metaRow
        case .skill:
            let inner = width - 32
            var h: CGFloat = 16 + 36 + 12
            h += CGFloat(lineCount(asset.title, font: skillTitle, width: inner, limit: 2)) * lineHeight(skillTitle)
            let description = SkillText.description(for: asset)
            if !description.isEmpty {
                let n = lineCount(description, font: body13, width: inner, limit: 3)
                h += 4 + CGFloat(n) * lineHeight(body13) + CGFloat(n - 1) * 3
            }
            return h + 4 + metaRow
        }
    }

    // Fonts mirrored from TextAssetCards.swift.
    private static let mono = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private static let skillTitle = NSFont.systemFont(ofSize: 15, weight: .semibold)
    private static let body13 = NSFont.systemFont(ofSize: 13)
    private static let chip = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private static let metaTitle = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let caption = NSFont.systemFont(ofSize: 12, weight: .medium)

    private static let layoutManager = NSLayoutManager()
    private static var lineHeights: [String: CGFloat] = [:]

    static func lineHeight(_ font: NSFont) -> CGFloat {
        let key = "\(font.fontName)-\(font.pointSize)"
        if let h = lineHeights[key] { return h }
        let h = layoutManager.defaultLineHeight(for: font)
        lineHeights[key] = h
        return h
    }

    /// Padded code well (16 pt around) with `lines` lines 5 pt apart.
    private static func codeBlock(lines: Int) -> CGFloat {
        let n = max(1, lines)
        return 32 + CGFloat(n) * lineHeight(mono) + CGFloat(n - 1) * TextCardStyle.codeLineSpacing
    }

    /// TextCardMetaRow: 12 pt vertical padding around the tallest of chip / title / caption.
    private static var metaRow: CGFloat {
        let chipHeight = lineHeight(chip) + 6
        return 24 + max(chipHeight, lineHeight(metaTitle), lineHeight(caption))
    }

    static func lineCount(_ text: String, font: NSFont, width: CGFloat, limit: Int) -> Int {
        guard !text.isEmpty, width > 0 else { return 1 }
        let rect = (String(text.prefix(600)) as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let n = Int((rect.height / lineHeight(font)).rounded())
        return min(limit, max(1, n))
    }
}

// MARK: - Grid view

/// Non-observable box for the live scroll rect: written on every scroll
/// frame without invalidating the view.
private final class ScrollTracker {
    var visible: CGRect = .zero
}

/// Visible window quantized into chunks, so state changes only when the
/// viewport (plus one screen of buffer each way) crosses a chunk boundary.
private struct ChunkWindow: Equatable {
    static let chunk: CGFloat = 400
    var lo: Int
    var hi: Int

    init(lo: Int, hi: Int) { self.lo = lo; self.hi = hi }

    /// `visible` in content coordinates; `originY` = the canvas top in content coordinates.
    init(visible: CGRect, originY: CGFloat) {
        let top = visible.minY - originY - visible.height
        let bottom = visible.maxY - originY + visible.height
        lo = Int((top / Self.chunk).rounded(.down))
        hi = Int((bottom / Self.chunk).rounded(.up))
    }

    var minY: CGFloat { CGFloat(lo) * Self.chunk }
    var maxY: CGFloat { CGFloat(hi) * Self.chunk }
}

/// A trackpad pinch in progress. `width` is the card width the fingers ask
/// for; the canvas is scaled to show it until a column change catches up.
private struct PinchState {
    var startWidth: CGFloat
    var width: CGFloat
    /// Pinch location in the scroll view (viewport points).
    var point: CGPoint
}

struct VirtualMasonryGrid<Header: View>: View {
    /// Builds the layout for the grid's real content width. Measured inside
    /// the scroll view, so a visible (legacy) scroller is already subtracted.
    let makeLayout: (CGFloat) -> VirtualMasonryLayout
    var columnAnimation: Animation = VirtualMasonryMotion.settle
    /// Column counts a pinch may reach (also capped by the width).
    var columnRange: ClosedRange<Int> = 2...12
    /// Trackpad pinch: called (without animation) with the column count the
    /// fingers have reached. The grid animates the change itself. nil = no pinch.
    var onPinchColumns: ((Int) -> Void)? = nil
    /// False while something covers the grid (viewer, settings, menus): the
    /// trackpad is read app-wide, so the grid must be told it isn't in front.
    /// Asked when a pinch happens, so the grid does not follow what it depends on.
    var pinchEnabled: () -> Bool = { true }
    /// The open asset (its card gets the accent border).
    var selectedID: UUID? = nil
    /// Thumbnail size (longest edge, px) for a card of the given size.
    let thumbnailSize: (AssetItem, CGSize) -> CGFloat
    /// The selected cards (drawn with a ring); read only where the canvas is
    /// built, so a change redraws just that.
    let selection: LibrarySelection
    let drag: LibraryDrag
    let dragItems: (AssetItem) -> [AssetItem]
    /// A card was clicked, with the modifier keys held.
    let onSelect: (AssetItem, NSEvent.ModifierFlags) -> Void
    /// The card under the pointer (nil = none), for the shared right-click catcher.
    let onHover: (AssetItem?) -> Void
    @ViewBuilder let header: () -> Header

    @State private var contentWidth: CGFloat = 0

    // The layout is built here and the grid's own state (pinch, motion,
    // scroll window…) lives in `VirtualMasonryGridBody`: a change of that
    // state re-runs only the inner body, not `makeLayout`, which reads every
    // asset (O(library) per call — several calls per pinch release).
    var body: some View {
        VirtualMasonryGridBody(
            layout: contentWidth > 0 ? makeLayout(contentWidth) : .empty,
            contentWidth: $contentWidth,
            columnAnimation: columnAnimation,
            columnRange: columnRange,
            onPinchColumns: onPinchColumns,
            pinchEnabled: pinchEnabled,
            selectedID: selectedID,
            thumbnailSize: thumbnailSize,
            selection: selection,
            drag: drag,
            dragItems: dragItems,
            onSelect: onSelect,
            onHover: onHover,
            header: header
        )
    }
}

private struct VirtualMasonryGridBody<Header: View>: View {
    let layout: VirtualMasonryLayout
    @Binding var contentWidth: CGFloat
    var columnAnimation: Animation = VirtualMasonryMotion.settle
    /// Column counts a pinch may reach (also capped by the width).
    var columnRange: ClosedRange<Int> = 2...12
    /// Trackpad pinch: called (without animation) with the column count the
    /// fingers have reached. The grid animates the change itself. nil = no pinch.
    var onPinchColumns: ((Int) -> Void)? = nil
    /// False while something covers the grid (viewer, settings, menus): the
    /// trackpad is read app-wide, so the grid must be told it isn't in front.
    /// Asked when a pinch happens, so the grid does not follow what it depends on.
    var pinchEnabled: () -> Bool = { true }
    /// The open asset (its card gets the accent border).
    var selectedID: UUID? = nil
    /// Thumbnail size (longest edge, px) for a card of the given size.
    let thumbnailSize: (AssetItem, CGSize) -> CGFloat
    /// The selected cards (drawn with a ring); read only where the canvas is
    /// built, so a change redraws just that.
    let selection: LibrarySelection
    let drag: LibraryDrag
    let dragItems: (AssetItem) -> [AssetItem]
    /// A card was clicked, with the modifier keys held.
    let onSelect: (AssetItem, NSEvent.ModifierFlags) -> Void
    /// The card under the pointer (nil = none), for the shared right-click catcher.
    let onHover: (AssetItem?) -> Void
    @ViewBuilder let header: () -> Header

    private static var contentSpace: String { "virtualMasonryContent" }
    private static var topPadding: CGFloat { PageMetrics.top }
    private static var bottomPadding: CGFloat { PageMetrics.bottom }
    private static var sidePadding: CGFloat { PageMetrics.side }

    /// The layout currently on screen. Lags `layout` by one frame during a
    /// column change (see `applyColumnChange`).
    @State private var shown: VirtualMasonryLayout?
    /// During a column change: the exact cards on the canvas, by id. The
    /// scroll window is ignored meanwhile, so no card is inserted or removed
    /// (no fades) while cards and scroll position animate. nil otherwise.
    @State private var frozen: Set<UUID>?
    @State private var window = ChunkWindow(lo: -3, hi: 6)
    @State private var canvasOriginY: CGFloat = 0
    @State private var position = ScrollPosition(edge: .top)
    @State private var tracker = ScrollTracker()
    @State private var transitionToken = 0
    /// Trackpad magnify events, read straight from AppKit (see `MagnifyMonitor`).
    @State private var magnify = MagnifyMonitor()
    /// Minimum canvas height while a column change is being set up: the
    /// scroll view clamps a scroll to its current content height, so a grid
    /// about to grow is grown (blank below) one frame before it scrolls.
    @State private var extentFloor: CGFloat = 0
    /// The scroll view's frame in window (SwiftUI global) coordinates.
    @State private var gridFrame: CGRect = .zero
    /// FLIP: during a column or list change every drawn card is placed once
    /// at its NEW frame and Core Animation moves it there from where it was
    /// on screen (`CardLayerCanvas`): start rects in canvas coordinates of
    /// the new layout, plus the cards that fade in. A new token = a new move.
    @State private var motion: CanvasMotion?
    /// Live pinch; nil when the fingers are off the trackpad.
    @State private var pinch: PinchState?
    /// Canvas point the live scale grows from (the content under the fingers).
    /// Kept after the pinch so the release animation shrinks to the same spot.
    @State private var scaleAnchor: CGPoint = .zero
    /// The fingers are off and the release relayout is under way; the scale
    /// stays until the new layout takes over in the same animation.
    @State private var pinchReleasing = false

    var body: some View {
        let current = shown ?? layout
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header()
                canvas(current)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        contentWidth = width
                    }
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .named(Self.contentSpace)).minY
                    } action: { origin in
                        canvasOriginY = origin
                        window = ChunkWindow(visible: tracker.visible, originY: origin)
                    }
            }
            .padding(.horizontal, Self.sidePadding)
            .padding(.top, Self.topPadding)
            .padding(.bottom, Self.bottomPadding)
            .coordinateSpace(.named(Self.contentSpace))
        }
        .scrollPosition($position)
        // No scroll bar (owner's call). A classic bar (mouse attached) also
        // appeared as soon as a zoom-in made a small library scrollable and
        // narrowed the grid by ~17 pt mid-zoom: that read as a window resize,
        // so the card under the fingers was lost and the zoom could stall.
        .scrollIndicators(.never)
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
            tracker.visible = rect
        }
        .onScrollGeometryChange(for: ChunkWindow.self) { [canvasOriginY] geo in
            ChunkWindow(visible: geo.visibleRect, originY: canvasOriginY)
        } action: { _, new in
            ScrollProbe.note(.window)
            window = new
        }
        .onChange(of: layout.key) { _, _ in apply(layout) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { gridFrame = $0 }
        // A grid that appears after an empty screen (launch, the first save,
        // switching library) can get its only scroll geometry while it is still
        // small, and nothing corrects it until a scroll: cards further down
        // were left out. The view's own size is always right.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            guard size.height > 1, tracker.visible.size != size else { return }
            tracker.visible.size = size
            window = ChunkWindow(visible: tracker.visible, originY: canvasOriginY)
        }
        .onAppear { magnify.install() }
        .onDisappear {
            magnify.remove()
            if pinch != nil { pinchEnded() }
        }
        // Fresh handler every render, so it never calls into a stale copy of
        // this view (old items / column closure).
        .background { MagnifyHandlerSlot(monitor: magnify, handler: handleMagnify) }
        #if DEBUG
        .task {
            // Screenshot hook, same as DebugInitialScroll: `--args -debugScrollY 300`.
            let y = UserDefaults.standard.double(forKey: "debugScrollY")
            guard y > 0 else { return }
            try? await Task.sleep(for: .milliseconds(600))
            position.scrollTo(y: y)
        }
        #endif
        #if DEBUG || SCROLLBENCH
        .task { await runDebugPinch() }
        #endif
    }

    // MARK: Canvas

    private func canvas(_ layout: VirtualMasonryLayout) -> some View {
        // Cards drawn at the pinch's width while the layout keeps its columns:
        // a GPU-only scale around the content under the fingers, so the grid
        // follows them with no relayout. (In canvas points, so a canvas grown
        // by `extentFloor` doesn't move the anchor.)
        let liveScale = pinch.map { $0.width / max(layout.columnWidth, 1) } ?? 1
        let slots = renderSet(layout).map {
            CanvasSlot(asset: layout.items[$0.index], frame: layout.frames[$0.index])
        }
        return CardLayerCanvas(
            slots: slots,
            motion: motion,
            scale: liveScale,
            anchor: scaleAnchor,
            // No hover or clicks while the grid zooms or re-arranges.
            interactive: pinch == nil && frozen == nil && selectedID == nil,
            selectedID: selectedID,
            thumbnailSize: thumbnailSize,
            picked: selection.ids,
            onSelect: onSelect,
            onBackgroundClick: { selection.clear() },
            dragItems: dragItems,
            drag: drag,
            onHover: onHover,
            onUpdate: { selection.canvas = $0 }
        )
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: max(layout.totalHeight, extentFloor), alignment: .top)
        // Core Animation moves the cards; SwiftUI must not animate the
        // canvas frame on top of that.
        .transaction { $0.animation = nil }
    }

    /// One drawn card. Identity is the asset id, never the index, so a card
    /// keeps its layer when it moves to another column.
    private struct Slot: Identifiable {
        let id: UUID
        let index: Int
    }

    /// Window cards (or the frozen set during a column change), in list order.
    /// While a pinch shrinks the canvas, also the cards the smaller canvas
    /// brings into view (a scale of 0.4 shows ~2.5 screens of it).
    private func renderSet(_ layout: VirtualMasonryLayout) -> [Slot] {
        var result: [Int]
        if let frozen {
            result = frozen.compactMap { layout.indexByID[$0] }.sorted()
        } else {
            result = layout.indices(from: window.minY, to: window.maxY)
            if let range = pinchVisibleRange(layout) {
                let extra = layout.indices(from: range.lowerBound, to: range.upperBound)
                result = Array(Set(result).union(extra)).sorted()
            }
        }
        return result.map { Slot(id: layout.items[$0].id, index: $0) }
    }

    /// Canvas y-range on screen under the live pinch scale (plus a margin),
    /// or nil when the canvas isn't shrunk.
    private func pinchVisibleRange(_ layout: VirtualMasonryLayout) -> ClosedRange<CGFloat>? {
        guard let pinch else { return nil }
        let scale = pinch.width / max(layout.columnWidth, 1)
        guard scale < 1, scale > 0.01 else { return nil }
        // A canvas point y shows at A + s·(y − A), A = the scale anchor.
        let a = scaleAnchor.y
        let top = tracker.visible.minY - canvasOriginY
        let bottom = top + tracker.visible.height
        let margin = tracker.visible.height * 0.25
        return (a + (top - a) / scale - margin)...(a + (bottom - a) / scale + margin)
    }

    // MARK: Pinch

    /// One trackpad magnify event. Read from AppKit instead of a SwiftUI
    /// `MagnifyGesture`: inside a scroll view that gesture could stop being
    /// recognized after quick repeated pinches (only rebuilding the grid
    /// revived it), and it has no "cancelled" phase.
    private func handleMagnify(_ event: NSEvent) {
        switch event.phase {
        case .began:
            guard pinchEnabled(), onPinchColumns != nil, let point = localPoint(of: event),
                  CGRect(origin: .zero, size: tracker.visible.size).contains(point) else { return }
            magnify.active = true
            magnify.point = point
            magnify.magnification = 1
            pinchChanged(magnification: 1, at: point)
        case .changed:
            guard magnify.active else { return }
            guard pinchEnabled() else {
                magnify.active = false
                pinchEnded()
                return
            }
            // A pinch that resumes after a release restarts from 1, or the
            // cards would jump by everything pinched before it.
            if pinch == nil { magnify.magnification = 1 }
            magnify.magnification *= 1 + event.magnification
            pinchChanged(magnification: magnify.magnification, at: magnify.point)
        case .ended, .cancelled:
            guard magnify.active else { return }
            magnify.active = false
            pinchEnded()
        default:
            break
        }
    }

    /// The event's location in the scroll view's own points. The ratio
    /// undoes any scale between the window and the grid (the app's ⌘+/⌘− zoom).
    private func localPoint(of event: NSEvent) -> CGPoint? {
        localPoint(inWindow: event.locationInWindow, of: event.window)
    }

    private func localPoint(inWindow location: NSPoint, of window: NSWindow?) -> CGPoint? {
        guard let view = window?.contentView, gridFrame.width > 0, gridFrame.height > 0 else { return nil }
        let p = view.convert(location, from: nil)
        let y = view.isFlipped ? p.y : view.bounds.height - p.y
        let size = tracker.visible.size
        return CGPoint(
            x: (p.x - gridFrame.minX) * size.width / gridFrame.width,
            y: (y - gridFrame.minY) * size.height / gridFrame.height
        )
    }

    /// Like Atlas: while the fingers move, the canvas is only scaled from the
    /// pinch point (GPU only, follows the fingers 1:1, the arrangement stays).
    /// On release the column count nearest the pinched card width is applied
    /// and every card glides to its new spot in one move (`pinchEnded`).
    private func pinchChanged(magnification: CGFloat, at point: CGPoint) {
        guard onPinchColumns != nil, !pinchReleasing, contentWidth > 0 else { return }
        let current = shown ?? layout
        guard current.columnCount > 0 else { return }

        var state = pinch ?? PinchState(
            startWidth: current.columnWidth, width: current.columnWidth, point: point
        )
        if pinch == nil {
            // Grow from the content under the fingers (canvas coordinates).
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                scaleAnchor = canvasPoint(atViewport: point)
                pinch = state
            }
        }

        let (lo, hi) = pinchBounds
        let smallest = VirtualMasonryLayout.columnWidth(columns: hi, width: contentWidth)
        let largest = VirtualMasonryLayout.columnWidth(columns: lo, width: contentWidth)
        // A trackpad can report a magnification of 0 at the extreme; a zero
        // scale would make every later division infinite.
        state.width = rubberBand(state.startWidth * max(magnification, 0.05), min: smallest, max: largest)
        // A short interactive spring smooths the trackpad's steps.
        withAnimation(VirtualMasonryMotion.follow) { pinch = state }
    }

    /// Fingers off: relayout at the column count whose card width is nearest
    /// the pinched one. The scale is dropped in the same animation as the
    /// relayout (`applyColumnChange`), so cards start from where they are drawn.
    private func pinchEnded() {
        guard let pinch, !pinchReleasing, let onPinchColumns, contentWidth > 0 else { return }
        let current = shown ?? layout
        let (lo, hi) = pinchBounds
        let target = nearestColumns(width: pinch.width, lo: lo, hi: hi)
        guard target != current.columnCount else {
            withAnimation(columnAnimation) { self.pinch = nil }
            return
        }
        pinchReleasing = true
        onPinchColumns(target)
        // Watchdog: a relayout normally ends the release at once. If none
        // came (nothing changed, or it took another path), settle anyway —
        // a release left open would block every later pinch.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard pinchReleasing else { return }
            pinchReleasing = false
            withAnimation(columnAnimation) { self.pinch = nil }
        }
    }

    private var pinchBounds: (Int, Int) {
        let hi = max(1, min(columnRange.upperBound, VirtualMasonryLayout.maxColumns(width: contentWidth)))
        return (min(columnRange.lowerBound, hi), hi)
    }

    /// Column count whose card width is nearest `width` (on a log scale, so
    /// halfway between two counts is the geometric middle of their widths).
    private func nearestColumns(width: CGFloat, lo: Int, hi: Int) -> Int {
        (lo...hi).min { a, b in
            abs(log(VirtualMasonryLayout.columnWidth(columns: a, width: contentWidth) / width))
                < abs(log(VirtualMasonryLayout.columnWidth(columns: b, width: contentWidth) / width))
        } ?? lo
    }

    /// Past the ends the scale keeps following, but ever more reluctantly.
    private func rubberBand(_ value: CGFloat, min lo: CGFloat, max hi: CGFloat) -> CGFloat {
        if value > hi { return hi * pow(value / hi, 0.3) }
        if value < lo { return lo * pow(value / lo, 0.3) }
        return value
    }

    /// Canvas coordinates of a point in the scroll view.
    private func canvasPoint(atViewport point: CGPoint) -> CGPoint {
        CGPoint(
            x: tracker.visible.minX + point.x - Self.sidePadding,
            y: tracker.visible.minY + point.y - canvasOriginY
        )
    }

    // MARK: Layout changes

    private func apply(_ new: VirtualMasonryLayout) {
        selection.layoutChanged(new)
        // First real layout (width just measured): show it as is.
        guard let old = shown, old.columnCount > 0 else { shown = new; return }
        // Animate only a column-count change at (about) the same width. A live
        // window resize — even one that drops a column — applies at once.
        let columnChange = old.columnCount != new.columnCount
            && abs(old.key.width - new.key.width) < 1
        if !columnChange, applyListChange(from: old, to: new) { return }
        guard columnChange else {
            shown = new     // inherits the caller's transaction (insert/delete animations)
            if frozen == nil { extentFloor = 0 }
            if pinchReleasing {
                pinchReleasing = false
                withAnimation(columnAnimation) { pinch = nil }
            }
            return
        }
        // Growing (zoom in): make room first, or the scroll that keeps the
        // card under the fingers would be clamped to the old, shorter grid
        // (in a small library it could not scroll at all, and the card ended
        // far down the screen).
        if new.totalHeight > max(old.totalHeight, extentFloor) + 1 {
            transitionToken += 1
            let token = transitionToken
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { extentFloor = new.totalHeight }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(16))
                guard token == transitionToken, shown?.key == old.key else {
                    if token == transitionToken { extentFloor = 0 }
                    return
                }
                applyColumnChange(from: old, to: new)
            }
            return
        }
        applyColumnChange(from: old, to: new)
    }

    /// An asset added, removed, re-sorted or resized at the same columns and
    /// width: the cards that stay glide to their new spots (FLIP, as for a
    /// column change), new ones fade and grow in, removed ones leave at once
    /// (a deleted card is already crumbling to dust over its spot). Returns
    /// false — nothing done — for big swaps (another category, a search) that
    /// should just switch, and while the grid is already moving.
    private func applyListChange(from old: VirtualMasonryLayout, to new: VirtualMasonryLayout) -> Bool {
        guard frozen == nil, pinch == nil, !pinchReleasing,
              old.columnCount == new.columnCount, abs(old.key.width - new.key.width) < 1,
              // The spacing slider: the cards follow it directly.
              old.spacing == new.spacing,
              !MotionPreference.isReduced else { return false }
        let oldIDs = Set(old.items.map(\.id))
        let newIDs = Set(new.items.map(\.id))
        let kept = oldIDs.intersection(newIDs)
        let changed = oldIDs.count + newIDs.count - 2 * kept.count
        guard !kept.isEmpty, changed <= 24 else { return false }

        // Cards on screen before (that stay) or after: everything else is
        // off screen at both ends and needs no motion.
        let drawnBefore = old.indices(from: window.minY, to: window.maxY).map { old.items[$0].id }
        let drawnAfter = new.indices(from: window.minY, to: window.maxY).map { new.items[$0].id }
        var cards = Set(drawnAfter)
        var from: [UUID: CGRect] = [:]
        var added: Set<UUID> = []
        for id in Set(drawnBefore).intersection(newIDs).union(drawnAfter) {
            cards.insert(id)
            if let f = old.frame(of: id) {
                from[id] = f
            } else if let f = new.frame(of: id) {
                // New card: grows from 94 % of its size.
                from[id] = f.insetBy(dx: f.width * 0.03, dy: f.height * 0.03)
                added.insert(id)
            }
        }
        guard from.contains(where: { id, f in added.contains(id) || f != new.frame(of: id) }) else {
            return false    // nothing on screen moves
        }

        transitionToken += 1
        let token = transitionToken
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            frozen = cards
            motion = CanvasMotion(token: token, from: from, appearing: added)
            shown = new
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(440))
            guard token == transitionToken else { return }
            withTransaction(still) {
                window = ChunkWindow(visible: tracker.visible, originY: canvasOriginY)
                frozen = nil
            }
        }
        return true
    }

    /// FLIP (see `motion`): in one frame, switch to the new layout and scroll
    /// so the anchor card stays put; draw what is drawn now plus what the new
    /// layout puts on screen, each starting from its current place on screen.
    /// The canvas glides them home with Core Animation (transforms only).
    /// Once settled the set is unfrozen.
    /// The anchor is the card under the fingers during a pinch, otherwise the
    /// card nearest the top edge.
    private func applyColumnChange(from old: VirtualMasonryLayout, to new: VirtualMasonryLayout) {
        let visible = tracker.visible
        let origin = canvasOriginY
        let viewport = max(visible.height, 1)
        let oldTop = visible.minY - origin
        let contentHeight = origin + new.totalHeight + Self.bottomPadding
        let maxTop = max(0, contentHeight - viewport)

        var newContentTop = visible.minY
        if let pinch {
            // Keep the content under the fingers under the fingers. It is
            // drawn scaled: canvas point y shows at A + s·(y − A), A = anchor.
            let scale = pinch.width / max(old.columnWidth, 1)
            let unscaled = canvasPoint(atViewport: pinch.point)
            let point = CGPoint(
                x: scaleAnchor.x + (unscaled.x - scaleAnchor.x) / scale,
                y: scaleAnchor.y + (unscaled.y - scaleAnchor.y) / scale
            )
            if let index = old.index(near: point) {
                let from = old.frames[index]
                let to = new.frames[new.indexByID[old.items[index].id] ?? index]
                let fy = min(1, max(0, (point.y - from.minY) / max(from.height, 1)))
                newContentTop = origin + to.minY + fy * to.height - pinch.point.y
            }
            newContentTop = min(max(0, newContentTop), maxTop)
        } else if visible.minY > 1 {
            // Anchor: the card nearest the top edge keeps its distance from it.
            let oldOnScreen = old.indices(from: oldTop, to: oldTop + viewport).map { old.items[$0].id }
            if let anchor = oldOnScreen.min(by: { a, b in
                abs((old.frame(of: a)?.minY ?? 0) - oldTop) < abs((old.frame(of: b)?.minY ?? 0) - oldTop)
            }), let from = old.frame(of: anchor), let to = new.frame(of: anchor) {
                newContentTop = origin + to.minY - (from.minY - oldTop)
            }
            newContentTop = min(max(0, newContentTop), maxTop)
        }

        // A canvas scaled below 1 by a pinch shows more than one screen.
        let slack = viewport * 0.25
        let newTop = newContentTop - origin
        let newOnScreen = new.indices(from: newTop - slack, to: newTop + viewport + slack)
            .map { new.items[$0].id }

        transitionToken += 1
        let token = transitionToken

        // Where each card is on screen now, in the new canvas coordinates:
        // its old frame, under the live pinch scale (canvas point p shows at
        // A + s·(p − A)), shifted by the scroll jump below.
        let liveScale = pinch.map { $0.width / max(old.columnWidth, 1) } ?? 1
        let a = scaleAnchor
        let shiftY = newContentTop - visible.minY
        func onScreen(_ f: CGRect) -> CGRect {
            CGRect(
                x: a.x + liveScale * (f.minX - a.x),
                y: a.y + liveScale * (f.minY - a.y) + shiftY,
                width: f.width * liveScale,
                height: f.height * liveScale
            )
        }
        // Only cards on screen before or after take part: a card off screen
        // at both ends would only cost a layout. (Rects are in new canvas
        // coordinates, so "on screen" is the new viewport.)
        let screen = (newTop - slack)...(newTop + viewport + slack)
        var cards = Set(newOnScreen)
        var from: [UUID: CGRect] = [:]
        for id in Set(renderSet(old).map(\.id)).union(newOnScreen) {
            guard let f = old.frame(of: id) else { continue }
            let r = onScreen(f)
            if cards.contains(id) || (r.maxY >= screen.lowerBound && r.minY <= screen.upperBound) {
                cards.insert(id)
                from[id] = r
            }
        }

        // Step 1 (no animation, one frame): the new layout and scroll
        // position, every card bent back to where it was — the screen looks
        // exactly as before. The pinch scale is folded into those rects.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            frozen = cards
            motion = CanvasMotion(token: token, from: from,
                                  scrollY: newContentTop != visible.minY ? newContentTop : nil)
            shown = new
            if pinchReleasing { pinch = nil }
            if newContentTop != visible.minY {
                position.scrollTo(y: newContentTop)
            }
        }
        pinchReleasing = false

        // The canvas starts the glide in this same frame (Core Animation,
        // transform only). Unfreeze once it has settled; the window (kept up
        // to date by scrolling meanwhile) takes over.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard token == transitionToken else { return }
            withTransaction(still) {
                window = ChunkWindow(visible: tracker.visible, originY: canvasOriginY)
                frozen = nil
                extentFloor = 0
            }
        }
    }

    // MARK: Debug

    #if DEBUG || SCROLLBENCH
    /// Scripted pinch through the real handlers, for frame-by-frame checks:
    /// `--args -debugPinch YES`. Pinches out and releases,
    /// then pinches in and releases — at the middle of the grid.
    private func runDebugPinch() async {
        guard UserDefaults.standard.bool(forKey: "debugPinch") else { return }
        try? await Task.sleep(for: .seconds(2.5))
        if UserDefaults.standard.bool(forKey: "debugPinchAnchor") {
            await runDebugPinchAnchor()
            return
        }
        let point = CGPoint(x: tracker.visible.width * 0.55, y: tracker.visible.height * 0.45)
        func sweep(_ from: CGFloat, _ to: CGFloat, seconds: Double) async {
            let steps = Int(seconds * 60)
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                pinchChanged(magnification: from * pow(to / from, t), at: point)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        // Zoom out far past the end (the old crash), hold, release; then zoom
        // in and release. Frame times are printed per phase.
        let meter = DebugFrameMeter()
        meter.begin("pinch-out")
        await sweep(1, 0.02, seconds: 1.4)
        meter.begin("hold")
        try? await Task.sleep(for: .seconds(0.4))
        meter.begin("release-out")
        pinchEnded()
        try? await Task.sleep(for: .seconds(0.6))
        meter.begin("idle")
        try? await Task.sleep(for: .seconds(1.0))
        meter.begin("pinch-in")
        await sweep(1, 3.2, seconds: 1.6)
        meter.begin("hold")
        try? await Task.sleep(for: .seconds(0.4))
        meter.begin("release-in")
        pinchEnded()
        try? await Task.sleep(for: .seconds(0.6))
        meter.finish()
        // A release that never finished leaves the pinch blocked (bug: the
        // grid stopped zooming until it was rebuilt).
        print("PINCH state releasing=\(pinchReleasing) pinch=\(pinch != nil) columns=\(shown?.columnCount ?? 0)")
        fflush(stdout)
    }

    /// Zoom out, then zoom in over a card low on screen: that card must end
    /// up under the fingers. Prints where it should be and where it is.
    private func runDebugPinchAnchor() async {
        func sweep(_ from: CGFloat, _ to: CGFloat, at point: CGPoint) async {
            for i in 0...60 {
                let t = CGFloat(i) / 60
                pinchChanged(magnification: from * pow(to / from, t), at: point)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        let mid = CGPoint(x: tracker.visible.width * 0.5, y: tracker.visible.height * 0.5)
        await sweep(1, 0.3, at: mid)
        pinchEnded()
        try? await Task.sleep(for: .seconds(1.0))
        for frac in [0.85, 0.5, 0.2] {
            let point = CGPoint(x: tracker.visible.width * 0.6, y: tracker.visible.height * frac)
            guard let layout = shown, let index = layout.index(near: canvasPoint(atViewport: point)) else {
                print("PINCH anchor: no card at \(point)"); continue
            }
            let id = layout.items[index].id
            let f0 = layout.frames[index]
            let fy = (canvasPoint(atViewport: point).y - f0.minY) / max(f0.height, 1)
            let cols0 = layout.columnCount
            await sweep(1, 2.2, at: point)
            pinchEnded()
            try? await Task.sleep(for: .seconds(1.0))
            guard let now = shown, let f = now.frame(of: id) else { continue }
            let onScreenY = canvasOriginY + f.minY + fy * f.height - tracker.visible.minY
            print("PINCH anchor frac=\(frac) cols \(cols0)->\(now.columnCount) want y=\(Int(point.y)) got y=\(Int(onScreenY)) top=\(Int(tracker.visible.minY)) viewport=\(Int(tracker.visible.height))")
            fflush(stdout)
            // Back out for the next round.
            await sweep(1, 1 / 2.2, at: mid)
            pinchEnded()
            try? await Task.sleep(for: .seconds(1.0))
        }
    }
    #endif
}

/// Motion for the grid's zoom, matched to the reference recording: the
/// settle after a change takes ~0.3 s and never overshoots.
enum VirtualMasonryMotion {
    /// Column change and pinch release: critically damped, ~0.3 s.
    static let settle = Animation.spring(duration: 0.32, bounce: 0)
    /// Live pinch updates: short enough to feel attached to the fingers.
    static let follow = Animation.interactiveSpring(response: 0.12, dampingFraction: 0.9)
}

#if DEBUG || SCROLLBENCH
/// Frame intervals from the window's display link, summarized per phase:
/// `PINCH <phase> frames=… avg=…ms worst=…ms over20ms=…`.
@MainActor
private final class DebugFrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var phase = ""
    private var intervals: [Double] = []

    func begin(_ name: String) {
        report()
        phase = name
        intervals = []
        last = 0
        if link == nil, let view = NSApp.windows.first(where: { $0.isVisible })?.contentView {
            let link = view.displayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    func finish() {
        report()
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        if last > 0 { intervals.append((link.timestamp - last) * 1000) }
        last = link.timestamp
    }

    private func report() {
        guard !phase.isEmpty, !intervals.isEmpty else { return }
        let avg = intervals.reduce(0, +) / Double(intervals.count)
        let worst = intervals.max() ?? 0
        let over = intervals.filter { $0 > 20 }.count
        let slow = intervals.enumerated().filter { $0.element > 20 }
            .map { "#\($0.offset):\(Int($0.element))" }.joined(separator: " ")
        if !slow.isEmpty { print("PINCH \(phase) slow frames \(slow)") }
        print(String(format: "PINCH %@ frames=%d avg=%.1fms worst=%.1fms over20ms=%d",
                     phase, intervals.count, avg, worst, over))
        fflush(stdout)
    }
}
#endif

/// App-wide trackpad magnify monitor for one grid. A plain class (not
/// observed): it is written on every event without re-rendering the grid.
@MainActor
private final class MagnifyMonitor {
    var active = false
    var point: CGPoint = .zero
    var magnification: CGFloat = 1
    var handler: ((NSEvent) -> Void)?
    private var token: Any?

    func install() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            self?.handler?(event)
            return event
        }
    }

    func remove() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
        active = false
        handler = nil
    }
}

/// Hands the monitor the grid's current handler on every render.
private struct MagnifyHandlerSlot: View {
    let monitor: MagnifyMonitor
    let handler: (NSEvent) -> Void

    var body: some View {
        monitor.handler = handler
        return Color.clear
    }
}
