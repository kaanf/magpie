//
//  VirtualMasonryGrid.swift
//  Magpie
//
//  Experimental "one table" masonry grid (see VIRTUAL_MASONRY_SPEC.md).
//
//  Instead of one LazyVStack per column, every card's frame is computed up
//  front (`VirtualMasonryLayout`) and only the cards near the viewport are
//  drawn, each placed by offset inside a single canvas. A card keeps the same
//  identity whatever column it lands in, so a column-count change moves cards
//  instead of recreating them.
//
//  Turned on with the hidden `virtualGrid` default
//  (`defaults write <bundle id> virtualGrid -bool YES`, or launch with
//  `--args -virtualGrid YES`). The old grid stays the default until measured.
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

    var columnCount: Int { columnIndices.count }

    static let empty = VirtualMasonryLayout(
        key: Key(items: 0, columns: 0, width: 0), items: [], frames: [],
        columnIndices: [], indexByID: [:], totalHeight: 0, columnWidth: 0
    )

    /// Shortest-column-first placement. The column of each card is chosen
    /// with width-independent units (1 / aspect ratio, as the column grid
    /// does), so a window resize never moves a card to another column; the
    /// real heights only set the y positions.
    static func make(
        key: Key,
        items: [AssetItem],
        spacing: CGFloat,
        height: (AssetItem, CGFloat) -> CGFloat
    ) -> VirtualMasonryLayout {
        let count = max(1, key.columns)
        let colWidth = max(100, (key.width - CGFloat(count - 1) * spacing) / CGFloat(count))
        var columnY = Array(repeating: CGFloat(0), count: count)
        var columnUnits = Array(repeating: CGFloat(0), count: count)
        var columnIndices = Array(repeating: [Int](), count: count)
        var frames: [CGRect] = []
        frames.reserveCapacity(items.count)
        var indexByID: [UUID: Int] = [:]
        indexByID.reserveCapacity(items.count)

        for (i, item) in items.enumerated() {
            var col = 0
            for c in 1..<count where columnUnits[c] < columnUnits[col] { col = c }
            columnUnits[col] += 1.0 / max(item.layoutAspectRatio, 0.01)
            let h = max(1, height(item, colWidth).rounded())
            let x = CGFloat(col) * (colWidth + spacing)
            frames.append(CGRect(x: x, y: columnY[col], width: colWidth, height: h))
            columnY[col] += h + spacing
            columnIndices[col].append(i)
            indexByID[item.id] = i
        }
        let total = max(0, (columnY.max() ?? 0) - spacing)
        return VirtualMasonryLayout(
            key: key, items: items, frames: frames, columnIndices: columnIndices,
            indexByID: indexByID, totalHeight: total, columnWidth: colWidth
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

struct VirtualMasonryGrid<Header: View, Card: View>: View {
    /// Builds the layout for the grid's real content width. Measured inside
    /// the scroll view, so a visible (legacy) scroller is already subtracted.
    let makeLayout: (CGFloat) -> VirtualMasonryLayout
    var columnAnimation: Animation = MagpieTheme.uiMotion
    @ViewBuilder let header: () -> Header
    /// Builds one card; gets the card's size (for thumbnail sizing).
    let card: (AssetItem, CGSize) -> Card

    private static var contentSpace: String { "virtualMasonryContent" }
    private static var topPadding: CGFloat { 8 }
    private static var bottomPadding: CGFloat { 32 }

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
    @State private var contentWidth: CGFloat = 0

    var body: some View {
        let layout = contentWidth > 0 ? makeLayout(contentWidth) : .empty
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
            .padding(.horizontal, 28)
            .padding(.top, Self.topPadding)
            .padding(.bottom, Self.bottomPadding)
            .coordinateSpace(.named(Self.contentSpace))
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
            tracker.visible = rect
        }
        .onScrollGeometryChange(for: ChunkWindow.self) { [canvasOriginY] geo in
            ChunkWindow(visible: geo.visibleRect, originY: canvasOriginY)
        } action: { _, new in
            window = new
        }
        .onChange(of: layout.key) { _, _ in apply(layout) }
        #if DEBUG
        .task {
            // Screenshot hook, same as DebugInitialScroll: `--args -debugScrollY 300`.
            let y = UserDefaults.standard.double(forKey: "debugScrollY")
            guard y > 0 else { return }
            try? await Task.sleep(for: .milliseconds(600))
            position.scrollTo(y: y)
        }
        #endif
    }

    // MARK: Canvas

    private func canvas(_ layout: VirtualMasonryLayout) -> some View {
        let renderIndices = renderSet(layout)
        return ZStack(alignment: .topLeading) {
            ForEach(renderIndices) { slot in
                let asset = layout.items[slot.index]
                let frame = layout.frames[slot.index]
                card(asset, frame.size)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    // During a column change cards only move: a card that
                    // joins or leaves the canvas then must not fade, or it
                    // shows as a translucent ghost over the moving cards.
                    .transition(frozen == nil ? Self.cardTransition : .identity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: layout.totalHeight, alignment: .top)
    }

    /// Insert / delete of an asset (same as the column grid).
    private static var cardTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.94)),
            removal: .opacity.combined(with: .scale(scale: 0.96))
        )
    }

    /// One drawn card. Identity is the asset id, never the index, so a card
    /// stays the same view when it moves to another column.
    private struct Slot: Identifiable {
        let id: UUID
        let index: Int
    }

    /// Window cards (or the frozen set during a column change), in list order.
    private func renderSet(_ layout: VirtualMasonryLayout) -> [Slot] {
        let result: [Int]
        if let frozen {
            result = frozen.compactMap { layout.indexByID[$0] }.sorted()
        } else {
            result = layout.indices(from: window.minY, to: window.maxY)
        }
        return result.map { Slot(id: layout.items[$0].id, index: $0) }
    }

    // MARK: Layout changes

    private func apply(_ new: VirtualMasonryLayout) {
        // First real layout (width just measured): show it as is.
        guard let old = shown, old.columnCount > 0 else { shown = new; return }
        // Animate only a column-count change at (about) the same width. A live
        // window resize — even one that drops a column — applies at once.
        let columnChange = old.columnCount != new.columnCount
            && abs(old.key.width - new.key.width) < 1
        guard columnChange else {
            shown = new     // inherits the caller's transaction (insert/delete animations)
            return
        }
        applyColumnChange(from: old, to: new)
    }

    /// Two steps, so cards entering the screen glide in from their old spot
    /// instead of popping in:
    ///  1. (no animation) keep the old layout, freeze the drawn set to what is
    ///     drawn now plus the cards that will be on screen in the new layout —
    ///     those appear at their old frames, mostly off screen;
    ///  2. (next frame, animated) switch to the new layout and scroll so the
    ///     top card stays where it was. Once the spring settles the set is
    ///     unfrozen and the window takes over again, without animation.
    private func applyColumnChange(from old: VirtualMasonryLayout, to new: VirtualMasonryLayout) {
        let visible = tracker.visible
        let origin = canvasOriginY
        let viewport = max(visible.height, 1)
        let oldTop = visible.minY - origin

        // Screen only (no buffer): what the user can actually see.
        let oldOnScreen = old.indices(from: oldTop, to: oldTop + viewport).map { old.items[$0].id }

        // Anchor: the card nearest the top edge keeps its distance from it.
        var newContentTop = visible.minY
        let atTop = visible.minY <= 1
        if !atTop, let anchor = oldOnScreen.min(by: { a, b in
            abs((old.frame(of: a)?.minY ?? 0) - oldTop) < abs((old.frame(of: b)?.minY ?? 0) - oldTop)
        }), let from = old.frame(of: anchor), let to = new.frame(of: anchor) {
            newContentTop = origin + to.minY - (from.minY - oldTop)
        }
        let contentHeight = origin + new.totalHeight + Self.bottomPadding
        newContentTop = min(max(0, newContentTop), max(0, contentHeight - viewport))
        if atTop { newContentTop = visible.minY }

        let newTop = newContentTop - origin
        let newOnScreen = new.indices(from: newTop, to: newTop + viewport).map { new.items[$0].id }

        transitionToken += 1
        let token = transitionToken

        // Step 1: insert incoming cards at their old frames, without animation.
        let drawnNow = frozen ?? Set(old.indices(from: window.minY, to: window.maxY).map { old.items[$0].id })
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            frozen = drawnNow.union(newOnScreen)
        }

        // Step 2: one frame later, move everything together.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            guard token == transitionToken else { return }
            withAnimation(columnAnimation) {
                shown = new
                if newContentTop != visible.minY {
                    position.scrollTo(y: newContentTop)
                }
            }
            // Unfreeze once the spring has settled; the window (kept up to
            // date by scrolling meanwhile) takes over.
            try? await Task.sleep(for: .milliseconds(600))
            guard token == transitionToken else { return }
            withTransaction(still) {
                window = ChunkWindow(visible: tracker.visible, originY: canvasOriginY)
                frozen = nil
            }
        }
    }
}
