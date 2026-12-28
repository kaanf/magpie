//
//  CardLayerCanvas.swift
//  Magpie
//
//  The library grid's cards, drawn by Core Animation instead of SwiftUI.
//
//  Each card is one CALayer inside a single AppKit view. A column change, a
//  list change or a pinch only sets layer frames and hands Core Animation a
//  transform animation; the animation then runs in the render server, so the
//  main thread does no work per frame while cards move (with one SwiftUI view
//  per card, every relayout re-evaluated hundreds of views in one frame and
//  dropped frames — measured with Time Profiler).
//
//  `VirtualMasonryGrid` still owns the layout, the scroll view, the pinch and
//  the decisions (which cards, from where, when); this file only draws them
//  and reports clicks and hovers back.
//
//  What a card shows is drawn natively for the media types (image, GIF,
//  video, a web link with its screenshot). Anything else (text cards, a link
//  still without a screenshot) is rendered once by SwiftUI into a bitmap
//  (`AssetCardView`) and shown as the layer's contents.
//

import AppKit
import Quartz
import QuartzCore
import SwiftUI

/// One card to draw: the asset and its frame in canvas coordinates.
struct CanvasSlot {
    let asset: AssetItem
    let frame: CGRect
}

/// Start of a FLIP move: every listed card is shown at its `from` rect (canvas
/// coordinates of the new layout) and animated to its real frame. Cards in
/// `appearing` also fade in. A new `token` starts a new move.
struct CanvasMotion {
    var token: Int
    var from: [UUID: CGRect]
    var appearing: Set<UUID> = []
    /// Scroll offset (enclosing scroll view's clip origin) the move lands at.
    /// The canvas applies it itself, in the same Core Animation commit as the
    /// new frames: SwiftUI's `ScrollPosition` lands a frame or more later, and
    /// that frame showed the new layout at the old offset — an empty screen.
    var scrollY: CGFloat? = nil
}

struct CardLayerCanvas: NSViewRepresentable {
    var slots: [CanvasSlot]
    var motion: CanvasMotion?
    /// Live pinch scale around `anchor` (canvas points). 1 = no pinch.
    var scale: CGFloat
    var anchor: CGPoint
    /// False while the grid zooms or re-arranges: no hover, no clicks.
    var interactive: Bool
    var selectedID: UUID?
    var thumbnailSize: (AssetItem, CGSize) -> CGFloat
    /// Cards selected in the library (`LibrarySelection`), drawn with a ring.
    var picked: Set<UUID>
    /// The mouse was clicked on a card (with these modifier keys).
    var onSelect: (AssetItem, NSEvent.ModifierFlags) -> Void
    var onBackgroundClick: () -> Void
    /// The cards a drag starting on this one takes along (empty = no drag).
    var dragItems: (AssetItem) -> [AssetItem]
    var drag: LibraryDrag
    var onHover: (AssetItem?) -> Void
    /// Hands the view to the selection (Quick Look, scrolling to a card).
    var onUpdate: (CardCanvasView) -> Void

    func makeNSView(context: Context) -> CardCanvasView {
        CardCanvasView()
    }

    func updateNSView(_ view: CardCanvasView, context: Context) {
        ScrollProbe.measure(.update) { apply(to: view, context: context) }
    }

    private func apply(to view: CardCanvasView, context: Context) {
        view.onSelect = onSelect
        view.onHover = onHover
        view.onBackgroundClick = onBackgroundClick
        view.dragItems = dragItems
        view.drag = drag
        onUpdate(view)
        // Reading the card fields here (inside updateNSView) lets SwiftUI
        // call this again when one of them changes — a renamed link, a
        // screenshot that arrived, colors from the backfill.
        let items = slots.compactMap { slot -> CardCanvasView.Item? in
            let asset = slot.asset
            guard !asset.isDeleted else { return nil }
            return CardCanvasView.Item(
                asset: asset,
                frame: slot.frame,
                look: CardLook(asset: asset),
                thumbnail: thumbnailSize(asset, slot.frame.size)
            )
        }
        view.update(
            items: items,
            motion: motion,
            scale: scale,
            anchor: anchor,
            interactive: interactive,
            selectedID: selectedID,
            picked: picked,
            dark: context.environment.colorScheme == .dark
        )
    }

    static func dismantleNSView(_ view: CardCanvasView, coordinator: ()) {
        view.teardown()
    }
}

/// Everything about an asset that changes how its card looks. Two equal
/// looks draw the same card, so a card is only rebuilt when this changes.
struct CardLook: Equatable {
    let type: AssetType
    let path: String
    let title: String
    let sourceURL: String
    let tint: String?
    /// A link whose screenshot is being taken.
    let isCapturing: Bool
    /// Text-card content (only read for text cards).
    let text: Int

    init(asset: AssetItem) {
        type = asset.assetType
        path = asset.relativeFilePath
        title = asset.title
        sourceURL = asset.sourceURL
        tint = asset.dominantColorsHex?.first
        isCapturing = type == .webLink && path.isEmpty && WebsiteScreenshotManager.shared.capturing.contains(asset.id)
        if asset.isTextAsset {
            var hasher = Hasher()
            hasher.combine(asset.codeContent)
            hasher.combine(asset.codeLanguage)
            hasher.combine(asset.notes)
            hasher.combine(asset.prompt)
            text = hasher.finalize()
        } else {
            text = 0
        }
    }

    /// Drawn with layers (thumbnail + small native extras); otherwise the
    /// card content is a SwiftUI bitmap.
    var isNative: Bool {
        switch type {
        case .image, .gif, .video: return true
        case .webLink: return !path.isEmpty
        default: return false
        }
    }
}

// MARK: - Motion

enum CardLayerMotion {
    /// Same feel as `VirtualMasonryMotion.settle` (spring, 0.32 s, no bounce).
    static func spring(keyPath: String) -> CASpringAnimation {
        let response = 0.32
        let stiffness = pow(2 * .pi / response, 2)
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 1
        a.stiffness = stiffness
        a.damping = 2 * sqrt(stiffness)     // critically damped
        a.initialVelocity = 0
        a.duration = a.settlingDuration
        a.fillMode = .backwards
        return a
    }

    /// The check appearing under the pointer.
    static func hover(keyPath: String) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.duration = CardStyle.hoverDuration
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        return a
    }
}

// MARK: - Canvas view

final class CardCanvasView: NSView {
    struct Item {
        let asset: AssetItem
        let frame: CGRect
        let look: CardLook
        let thumbnail: CGFloat
    }

    var onSelect: ((AssetItem, NSEvent.ModifierFlags) -> Void)?
    var onBackgroundClick: (() -> Void)?
    var dragItems: ((AssetItem) -> [AssetItem])?
    var drag: LibraryDrag?
    private var pressPoint: NSPoint = .zero
    /// True while Quick Look previews cards of this grid.
    var controlsPreviewPanel = false
    var onHover: ((AssetItem?) -> Void)?

    /// Holds the card layers; its sublayer transform is the live pinch scale.
    private let content = CALayer()
    private var cards: [UUID: CardLayer] = [:]
    private var items: [Item] = []
    private var lastMotionToken: Int?
    private var scale: CGFloat = 1
    private var interactive = true
    private var selectedID: UUID?
    private var dark = true
    private var hovered: UUID?
    /// The pointer is the hand because of a card.
    private var showsHand = false
    private var pressed: UUID?
    private var scrollObserver: NSObjectProtocol?
    /// While the grid scrolls the hovered card is still tracked (right-click,
    /// dust frame) but not drawn hovered: cards sliding under a still pointer
    /// would otherwise pop up one after another. Back 0.25 s after it stops.
    private var hoverQuiet = false
    private var hoverQuietEnd: DispatchWorkItem?
    /// Thumbnails waiting to be put on screen (see `enqueue`).
    private var pendingShows: [ObjectIdentifier: PendingShow] = [:]
    private var showLink: CADisplayLink?
    private var lastScroll: CFTimeInterval = 0
    private var lastMotion: CFTimeInterval = 0

    struct PendingShow {
        weak var card: CardLayer?
        let image: NSImage
        let path: String
        let fade: Bool
        let pixels: Int
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var wantsUpdateLayer: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        content.anchorPoint = .zero
        content.masksToBounds = false
        layer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func teardown() {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        hoverQuietEnd?.cancel()
        showLink?.invalidate()
        showLink = nil
        pendingShows = [:]
        cards.values.forEach { $0.cancelLoad() }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        cards.values.forEach { $0.setContentsScale(scale) }
    }

    /// The grid on the page shown last.
    private(set) static weak var current: CardCanvasView?

    /// Where these cards are in the visible part of the page (y down); not those out of view.
    func visibleFrames(of ids: Set<UUID>) -> [CGRect] {
        let visible = visibleRect
        return items.filter { ids.contains($0.asset.id) && $0.frame.intersects(visible) }
            .map { $0.frame.offsetBy(dx: -visible.minX, dy: -visible.minY) }
    }

    /// What a card shows, also when it is scrolled away and has no layer. `size`: its size on the page.
    func picture(of asset: AssetItem, size: CGSize) -> CGImage? {
        if let shown = cards[asset.id]?.shownContents { return shown }
        let backing = window?.backingScaleFactor ?? 2
        let path = asset.relativeFilePath
        if !path.isEmpty, let cached = CardLayer.bestCached(path: path, wanted: ImageCache.bucket(for: size.width * backing)) {
            return cached.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return CardLayer.drawing(of: asset, size: size, dark: dark, backing: backing)
    }

    /// Pictures of these cards for the dust, without their selection: call just before they leave.
    func dustCards(of ids: Set<UUID>) -> [DustEffect.Card] {
        let visible = visibleRect
        let leaving = items.filter { ids.contains($0.asset.id) && $0.frame.intersects(visible) }
        for item in leaving {
            cards[item.asset.id]?.setPicked(false, dark: dark)
            cards[item.asset.id]?.setHovered(false, dark: dark, selected: false)
        }
        return DustEffect.pictures(of: leaving.map(\.frame), in: self, radius: CardStyle.radius)
    }

    #if DEBUG || SCROLLBENCH
    var debugVisibleIDs: [UUID] { items.filter { $0.frame.intersects(visibleRect) }.map(\.asset.id) }
    #endif

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { Self.current = self }
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        // Content moving under a still pointer (scrolling) changes the
        // hovered card too.
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.didScroll() }
            }
        }
        viewDidChangeBackingProperties()
        ScrollProbe.attach(to: self) { [weak self] in self?.cards.count ?? 0 }
        if let space = window?.colorSpace?.cgColorSpace, ThumbnailPipeline.displayColorSpace == nil {
            ThumbnailPipeline.displayColorSpace = space
        }
    }

    // MARK: Update

    func update(items newItems: [Item], motion: CanvasMotion?, scale newScale: CGFloat,
                anchor: CGPoint, interactive newInteractive: Bool, selectedID newSelected: UUID?,
                picked: Set<UUID> = [], dark newDark: Bool) {
        let backing = window?.backingScaleFactor ?? 2
        let themeChanged = newDark != dark
        dark = newDark
        let previousSelected = selectedID
        selectedID = newSelected

        let startsMotion = motion.map { $0.token != lastMotionToken } ?? false
        if let motion { lastMotionToken = motion.token }
        if startsMotion { lastMotion = CACurrentMediaTime() }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if startsMotion, let y = motion?.scrollY { scrollEnclosing(to: y) }

        // Cards that left the canvas go at once (a deleted one is already
        // crumbling to dust over its spot).
        let ids = Set(newItems.map(\.asset.id))
        for (id, card) in cards where !ids.contains(id) {
            card.cancelLoad()
            dropPending(card)
            card.removeFromSuperlayer()
            cards[id] = nil
        }

        let radius = CardStyle.radius
        for item in newItems {
            let id = item.asset.id
            let card: CardLayer
            if let existing = cards[id] {
                card = existing
            } else {
                card = CardLayer()
                card.canvas = self
                ScrollProbe.note(.newLayer)
                card.setContentsScale(backing)
                content.addSublayer(card)
                cards[id] = card
            }
            card.setRadius(radius)
            card.place(item.frame)
            card.configure(asset: item.asset, look: item.look, thumbnail: item.thumbnail,
                           dark: dark, themeChanged: themeChanged, backing: backing)
            card.setSelected(id == selectedID, dark: dark)
            card.setPicked(picked.contains(id), dark: dark)
        }
        items = newItems

        // Live pinch scale. A new move takes over from the scale in the same
        // transaction (its from-rects already include it); a pinch let go
        // without a relayout settles back; finger steps follow directly.
        let target = Self.scaleTransform(newScale, anchor: anchor)
        if startsMotion || newScale == scale {
            // Drop a finger-follow still running: it would keep scaling the
            // canvas on top of from-rects that already include the scale, so
            // the cards started off screen (a blank flash on release).
            if startsMotion { content.removeAnimation(forKey: "sublayerTransform") }
            content.sublayerTransform = target
        } else if newScale == 1 {
            animate(content, keyPath: "sublayerTransform", to: target, with: CardLayerMotion.spring(keyPath: "sublayerTransform"))
        } else {
            let follow = CABasicAnimation(keyPath: "sublayerTransform")
            follow.duration = 0.1
            follow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animate(content, keyPath: "sublayerTransform", to: target, with: follow)
        }
        scale = newScale

        if startsMotion, let motion {
            for (id, from) in motion.from {
                guard let card = cards[id] else { continue }
                card.flip(from: from, fadeIn: motion.appearing.contains(id))
            }
        }
        CATransaction.commit()

        // The viewer opens and closes through the selection (HeroTransition).
        if hasUpdated {
            if previousSelected == nil, let id = newSelected {
                viewerOpened(id)
            } else if let id = previousSelected, newSelected == nil {
                viewerClosed(id)
            }
        }
        hasUpdated = true

        if newInteractive != interactive {
            interactive = newInteractive
            if interactive { refreshHoverFromPointer() } else { setHovered(nil) }
        } else if let hovered, cards[hovered] == nil {
            setHovered(nil)
        }
    }

    /// Moves the enclosing scroll view now (see `CanvasMotion.scrollY`).
    private func scrollEnclosing(to y: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        guard abs(clip.bounds.minY - y) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Shows the presentation value now and animates to `value`.
    private func animate(_ layer: CALayer, keyPath: String, to value: CATransform3D, with animation: CABasicAnimation) {
        let current = (layer.presentation() ?? layer).value(forKeyPath: keyPath) as? CATransform3D
        layer.setValue(value, forKeyPath: keyPath)
        animation.fromValue = current.map { NSValue(caTransform3D: $0) }
        animation.toValue = NSValue(caTransform3D: value)
        layer.add(animation, forKey: keyPath)
    }

    /// Scale `s` around canvas point `a`: p → a + s·(p − a).
    private static func scaleTransform(_ s: CGFloat, anchor a: CGPoint) -> CATransform3D {
        guard s != 1 else { return CATransform3DIdentity }
        var t = CATransform3DMakeTranslation(a.x, a.y, 0)
        t = CATransform3DScale(t, s, s, 1)
        return CATransform3DTranslate(t, -a.x, -a.y, 0)
    }

    // MARK: Viewer transition (HeroTransition.swift)

    private var hasUpdated = false
    /// The asset the viewer was just opened on, until the viewer claims it.
    private var openingID: UUID?
    private var openingTime: CFTimeInterval = 0
    /// Cards pushed out while the viewer is open.
    private var scattered: Set<UUID> = []
    /// The card whose flying copy stands in for it.
    private var heroHiddenID: UUID?

    /// Cards on (or just around) the screen.
    private var onScreenItems: [Item] {
        let visible = visibleRect.insetBy(dx: -40, dy: -120)
        return items.filter { $0.frame.intersects(visible) }
    }

    /// The camera's centre: the card's centre when it is on screen.
    private func anchor(for id: UUID) -> CGPoint {
        if let frame = items.first(where: { $0.asset.id == id })?.frame, visibleRect.intersects(frame) {
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        return CGPoint(x: visibleRect.midX, y: visibleRect.midY)
    }

    /// How hard the opened card shoves the others aside: by how much its image
    /// grows in the viewer.
    private func push(for id: UUID) -> CGFloat {
        let card = items.first { $0.asset.id == id }?.frame.size ?? CGSize(width: 240, height: 240)
        return HeroMotion.push(card: card, stage: viewerStage.size)
    }

    /// Where the viewer's image area will be, in canvas coordinates: the grid
    /// minus the stage padding (AssetDetailView.stage). The viewer always opens
    /// with its inspector closed.
    private var viewerStage: CGRect {
        CGRect(x: visibleRect.minX + ViewerMetrics.side, y: visibleRect.minY + ViewerMetrics.top,
               width: max(200, visibleRect.width - 2 * ViewerMetrics.side),
               height: max(200, visibleRect.height - ViewerMetrics.top - ViewerMetrics.bottom))
    }

    /// The card's shape fitted into the viewer's stage, in window coordinates.
    private func viewerEstimate(for card: CGSize) -> CGRect {
        let stage = viewerStage
        let scale = min(stage.width / card.width, stage.height / card.height)
        let size = CGSize(width: card.width * scale, height: card.height * scale)
        return convert(CGRect(x: stage.midX - size.width / 2, y: stage.midY - size.height / 2,
                              width: size.width, height: size.height), to: nil)
    }

    private func viewerOpened(_ id: UUID) {
        openingID = id
        openingTime = CACurrentMediaTime()
        HeroTransition.shared.canvas = self
        guard HeroMotion.allowed, window != nil else { return }
        setHovered(nil)
        let anchor = anchor(for: id), push = push(for: id)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for item in onScreenItems {
            guard let card = cards[item.asset.id] else { continue }
            let center = CGPoint(x: item.frame.midX, y: item.frame.midY)
            card.scatter(HeroMotion.pushed(center: center, anchor: anchor, push: push))
            scattered.insert(item.asset.id)
        }
        // Other types have no flying image; their viewer just fades in.
        if let item = items.first(where: { $0.asset.id == id }), item.asset.assetType == .image,
           item.frame.width > 0, item.frame.height > 0 {
            HeroTransition.shared.takeOff(canvas: self, assetID: id, towards: viewerEstimate(for: item.frame.size), dark: dark)
        }
        CATransaction.commit()
    }

    private func viewerClosed(_ id: UUID) {
        openingID = nil
        // The card the viewer was opened from: after ←/→ another one closes.
        if let heroHiddenID { setHeroHidden(heroHiddenID, false) }
        guard HeroMotion.allowed else {
            restoreScattered()
            return
        }
        let anchor = anchor(for: id), push = push(for: id)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Everything on screen gathers in, even cards that were not pushed out
        // (another spot after ←/→ in the viewer): the camera pulls back.
        var ids = Set(onScreenItems.map(\.asset.id))
        ids.formUnion(scattered)
        for itemID in ids {
            guard let card = cards[itemID], let item = items.first(where: { $0.asset.id == itemID }) else { continue }
            let center = CGPoint(x: item.frame.midX, y: item.frame.midY)
            card.gather(from: HeroMotion.pushed(center: center, anchor: anchor, push: push))
        }
        scattered = []
        CATransaction.commit()
        HeroTransition.shared.startClose(canvas: self, assetID: id)
    }

    private func restoreScattered() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for id in scattered { cards[id]?.resetScatter() }
        scattered = []
        CATransaction.commit()
    }

    /// The viewer asks once whether it was just opened on `id` from here.
    func takeOpening(_ id: UUID) -> Bool {
        guard openingID == id, CACurrentMediaTime() - openingTime < 0.6 else { return false }
        openingID = nil
        return true
    }

    /// The card's pixels and window frame, when it is on screen with a
    /// thumbnail.
    func heroSource(for id: UUID) -> HeroSource? {
        guard window != nil, let item = items.first(where: { $0.asset.id == id }),
              visibleRect.intersects(item.frame),
              let contents = cards[id]?.heroContents else { return nil }
        return HeroSource(contents: contents, windowRect: convert(item.frame, to: nil))
    }

    var isDark: Bool { dark }

    /// Hides the card while its flying copy is in the air.
    func setHeroHidden(_ id: UUID, _ hidden: Bool) {
        heroHiddenID = hidden ? id : (heroHiddenID == id ? nil : heroHiddenID)
        guard let card = cards[id] else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.isHidden = hidden
        CATransaction.commit()
    }

    // MARK: Hover and clicks

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self
        ))
    }

    private func item(at point: CGPoint) -> Item? {
        // Last drawn wins, like the z-order.
        items.last { $0.frame.contains(point) }
    }

    private func refreshHoverFromPointer() {
        guard interactive, let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(point) else { setHovered(nil); return }
        setHovered(item(at: point)?.asset.id)
    }

    private func setHovered(_ id: UUID?) {
        guard id != hovered else {
            if let id { reportFrame(of: id) }
            return
        }
        if let old = hovered {
            if !hoverQuiet { cards[old]?.setHovered(false, dark: dark, selected: old == selectedID) }
            CardFrameTracker.frames[old] = nil
        }
        hovered = id
        if let id {
            if !hoverQuiet {
                ScrollProbe.note(.hover)
                cards[id]?.setHovered(true, dark: dark, selected: id == selectedID)
                prepareBackdrop(id)
            }
            reportFrame(of: id)
        }
        updateCursor()
        onHover?(id.flatMap { id in items.first { $0.asset.id == id }?.asset })
    }

    /// Window frame of the hovered card (SwiftUI `.global`: top-left origin),
    /// for the spotlight of its right-click menu (CardSpotlight).
    private func reportFrame(of id: UUID) {
        guard let frame = items.first(where: { $0.asset.id == id })?.frame,
              let content = window?.contentView else { return }
        let r = convert(frame, to: nil)
        let height = content.bounds.height
        CardFrameTracker.frames[id] = CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
    }

    // MARK: Scrolling

    private func didScroll() {
        lastScroll = CACurrentMediaTime()
        if !hoverQuiet {
            hoverQuiet = true
            if let hovered { cards[hovered]?.setHovered(false, dark: dark, selected: hovered == selectedID) }
        }
        // Keep tracking the card under the pointer (no hover drawn).
        refreshHoverFromPointer()
        hoverQuietEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.endHoverQuiet() }
        }
        hoverQuietEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: end)
    }

    private func endHoverQuiet() {
        hoverQuiet = false
        refreshHoverFromPointer()
        if interactive, let hovered {
            cards[hovered]?.setHovered(true, dark: dark, selected: hovered == selectedID)
            prepareBackdrop(hovered)
        }
    }

    /// The viewer's blurred background is made while the pointer is on the card
    /// (at the latest on mouse down), from the thumbnail already on screen.
    private func prepareBackdrop(_ id: UUID) {
        guard let asset = items.first(where: { $0.asset.id == id })?.asset else { return }
        switch asset.assetType {
        case .image, .gif, .video, .webLink:
            ViewerBackdrop.prepare(asset.relativeFilePath, pixels: cards[id]?.heroContents)
        case .codeSnippet, .mcpServer, .skill:
            break
        }
    }

    // MARK: Thumbnail queue

    /// Pixels of new thumbnails put on screen per frame while the grid moves.
    /// Each new image is uploaded to the GPU in the frame it first shows; a
    /// fast scroll used to bring several large ones in the same frame, and
    /// that frame was late. At least one image always goes per frame.
    private static let pixelsPerFrame = 2_400_000

    /// The grid is scrolling or re-arranging (uploads are spread out then).
    private var isMoving: Bool {
        let now = CACurrentMediaTime()
        return now - lastScroll < 0.15 || now - lastMotion < 0.5
    }

    /// Called by a card when its thumbnail is ready. Shown at once when the
    /// grid is still; otherwise queued and shown over the next frames,
    /// cards nearest the middle of the screen first.
    fileprivate func enqueue(_ card: CardLayer, image: NSImage, path: String, fade: Bool) {
        let pixels: Int
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            pixels = cg.width * cg.height
        } else {
            pixels = Int(image.size.width * image.size.height * 4)
        }
        pendingShows[ObjectIdentifier(card)] = PendingShow(card: card, image: image, path: path, fade: fade, pixels: pixels)
        if isMoving {
            startShowLink()
        } else {
            drainShows(budget: .max)
        }
    }

    fileprivate func dropPending(_ card: CardLayer) {
        pendingShows[ObjectIdentifier(card)] = nil
    }

    private func startShowLink() {
        if showLink == nil {
            let link = displayLink(target: self, selector: #selector(showTick(_:)))
            link.add(to: .main, forMode: .common)
            showLink = link
        }
        showLink?.isPaused = false
    }

    @objc private func showTick(_ link: CADisplayLink) {
        drainShows(budget: isMoving ? Self.pixelsPerFrame : .max)
        if pendingShows.isEmpty { link.isPaused = true }
    }

    private func drainShows(budget: Int) {
        guard !pendingShows.isEmpty else { return }
        let center = CGPoint(x: visibleRect.midX, y: visibleRect.midY)
        let ordered = pendingShows.sorted { a, b in
            distance(a.value.card, to: center) < distance(b.value.card, to: center)
        }
        var spent = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (key, show) in ordered {
            if spent > 0, spent + show.pixels > budget { break }
            pendingShows[key] = nil
            guard let card = show.card, card.superlayer != nil else { continue }
            card.present(show.image, path: show.path, fade: show.fade)
            spent += show.pixels
        }
        CATransaction.commit()
    }

    private func distance(_ card: CardLayer?, to point: CGPoint) -> CGFloat {
        guard let card else { return .greatestFiniteMagnitude }
        return abs(card.position.y - point.y) + abs(card.position.x - point.x) * 0.25
    }

    override func mouseMoved(with event: NSEvent) {
        guard interactive else { return }
        setHovered(item(at: convert(event.locationInWindow, from: nil))?.asset.id)
        updateCursor()
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    /// The pointing hand over a card, unless something floating covers it.
    private func updateCursor() {
        guard let window, window.isKeyWindow else { return }
        let isOnCard = interactive && hovered != nil
            && window.contentView?.hitTest(window.mouseLocationOutsideOfEventStream) === self
        guard isOnCard || showsHand else { return }
        showsHand = isOnCard
        (isOnCard ? NSCursor.pointingHand : .arrow).set()
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(nil)
    }

    override func mouseDown(with event: NSEvent) {
        guard interactive else { pressed = nil; return }
        pressPoint = event.locationInWindow
        pressed = item(at: convert(event.locationInWindow, from: nil))?.asset.id
        if let pressed { prepareBackdrop(pressed) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard interactive else { return }
        let point = convert(event.locationInWindow, from: nil)
        let hit = item(at: point)
        if let hit, hit.asset.id == pressed {
            // The circle in a card's corner selects it, like a ⌘-click.
            let onCheck = cards[hit.asset.id]?.checkContains(point) ?? false
            onSelect?(hit.asset, onCheck ? event.modifierFlags.union(.command) : event.modifierFlags)
        } else if hit == nil, pressed == nil {
            onBackgroundClick?()
        }
    }

    // MARK: Dragging out (LibraryDrag.swift)

    override func mouseDragged(with event: NSEvent) {
        guard interactive, let pressed, let drag, !drag.isActive,
              hypot(event.locationInWindow.x - pressPoint.x, event.locationInWindow.y - pressPoint.y) > 5,
              let asset = items.first(where: { $0.asset.id == pressed })?.asset else { return }
        // Keep the pressed card on top of the pile.
        let assets = (dragItems?(asset) ?? []).sorted { a, _ in a.id == pressed }
        let point = convert(event.locationInWindow, from: nil)
        let sendable = assets.compactMap { asset in
            LibraryDrag.pasteboardItem(for: asset).map { (asset: asset, writer: $0) }
        }
        let dragged = sendable.map(\.asset)
        // The first item draws the whole pile, the others nothing: the system's
        // own pile makes the cards behind half transparent and hardly fans them.
        let pile = dragPreview(for: Array(dragged.prefix(CardStyle.pile.count)))
        // Several cards hang from the pointer by the top card's corner, so the
        // system's count badge sits there and not in the middle of the picture.
        let center = dragged.count > 1 ? dragSize(of: dragged[0]) : .zero
        let draggingItems = sendable.enumerated().map { index, entry in
            let item = NSDraggingItem(pasteboardWriter: entry.writer)
            let preview = index == 0 ? pile : NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true }
            item.setDraggingFrame(NSRect(x: point.x + center.width / 2 - preview.size.width / 2,
                                         y: point.y + (isFlipped ? 1 : -1) * center.height / 2 - preview.size.height / 2,
                                         width: preview.size.width, height: preview.size.height),
                                  contents: preview)
            return item
        }
        guard !draggingItems.isEmpty else { return }
        self.pressed = nil      // letting go is a drop, not a click
        setHovered(nil)
        drag.begin(dragged)
        dragged.forEach { cards[$0.id]?.setLifted(true) }
        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        session.draggingFormation = .none
    }

    /// The dragged cards as one picture, small enough to see what is under it:
    /// the first card straight on top, the others fanned out behind it.
    private func dragPreview(for assets: [AssetItem]) -> NSImage {
        let pictures = assets.map { asset in
            let contents = cards[asset.id]?.heroContents
                ?? ImageCache.shared.anyCachedImage(for: asset.relativeFilePath)?
                    .cgImage(forProposedRect: nil, context: nil, hints: nil)
            return (contents: contents, size: dragSize(of: asset))
        }
        guard pictures.count > 1 else {
            return NSImage(size: pictures.first?.size ?? .zero, flipped: false) { rect in
                Self.drawDragCard(pictures.first?.contents, in: rect)
                return true
            }
        }
        // Room for the tilted corners and the shadows.
        return NSImage(size: NSSize(width: 220, height: 220), flipped: false) { rect in
            for (picture, place) in zip(pictures, CardStyle.pile).reversed() {
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: rect.midX + place.offset.width, yBy: rect.midY + place.offset.height)
                transform.rotate(byDegrees: place.angle)
                transform.concat()
                let card = NSRect(x: -picture.size.width / 2, y: -picture.size.height / 2,
                                  width: picture.size.width, height: picture.size.height)
                // A white edge and a shadow keep similar pictures apart.
                let edge = card.insetBy(dx: -CardStyle.pileEdge, dy: -CardStyle.pileEdge)
                let radius = CardStyle.radius + CardStyle.pileEdge
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = .black.withAlphaComponent(0.3)
                shadow.shadowBlurRadius = 6
                shadow.shadowOffset = NSSize(width: 0, height: -2)
                shadow.set()
                NSColor.white.setFill()
                NSBezierPath(roundedRect: edge, xRadius: radius, yRadius: radius).fill()
                NSGraphicsContext.restoreGraphicsState()
                Self.drawDragCard(picture.contents, in: card)
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
    }

    private func dragSize(of asset: AssetItem) -> NSSize {
        let aspect = max(0.2, min(5, asset.aspectRatio))
        return aspect >= 1 ? NSSize(width: 120, height: 120 / aspect) : NSSize(width: 120 * aspect, height: 120)
    }

    private static func drawDragCard(_ contents: CGImage?, in rect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: rect, xRadius: CardStyle.radius, yRadius: CardStyle.radius).addClip()
        NSColor.gray.setFill()
        rect.fill()
        guard let contents else { return }
        // Fill the frame, like the card does.
        let scale = max(rect.width / CGFloat(contents.width), rect.height / CGFloat(contents.height))
        let drawn = NSSize(width: CGFloat(contents.width) * scale, height: CGFloat(contents.height) * scale)
        NSImage(cgImage: contents, size: drawn).draw(in: NSRect(
            x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
            width: drawn.width, height: drawn.height))
    }

    /// Screen point → window point with a top-left origin (SwiftUI `.global`);
    /// nil outside the window.
    private func windowPoint(fromScreen point: NSPoint) -> CGPoint? {
        window?.topLeftPoint(fromScreen: point)
    }

    // MARK: Selection (LibrarySelection.swift)

    /// Scrolls just enough to show a card (canvas coordinates) clear of the
    /// toolbar above and the dock below.
    func reveal(_ frame: CGRect) {
        guard let scrollView = enclosingScrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let windowTop = window?.contentView.map { $0.bounds.height } ?? 0
        let gridTop = convert(visibleRect, to: nil).maxY
        let covered = max(0, WindowChrome.shared.toolbarHeight - max(0, windowTop - gridTop))
        let top = visibleRect.minY + covered + 16
        let bottom = visibleRect.maxY - 76
        var delta: CGFloat = 0
        // A card taller than the screen shows its top.
        if frame.minY < top || frame.height > bottom - top {
            delta = frame.minY - top
        } else if frame.maxY > bottom {
            delta = frame.maxY - bottom
        }
        guard abs(delta) > 0.5 else { return }
        let insets = scrollView.contentInsets
        let lowest = max(-insets.top, document.frame.height + insets.bottom - clip.bounds.height)
        let y = min(max(-insets.top, clip.bounds.minY + delta), lowest)
        let target = NSPoint(x: clip.bounds.minX, y: y)
        if MotionPreference.isReduced {
            clip.scroll(to: target)
            scrollView.reflectScrolledClipView(clip)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(target)
            }
            scrollView.reflectScrolledClipView(clip)
        }
    }

    func screenFrame(of id: UUID) -> NSRect? {
        guard let window, let frame = items.first(where: { $0.asset.id == id })?.frame,
              visibleRect.intersects(frame) else { return nil }
        return window.convertToScreen(convert(frame, to: nil))
    }

    // Only while previewing: a focused canvas is not wanted otherwise.
    override var acceptsFirstResponder: Bool { controlsPreviewPanel }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { controlsPreviewPanel }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { LibraryQuickLook.shared.begin(panel) }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { LibraryQuickLook.shared.end(panel) }
}

extension CardCanvasView: NSDraggingSource {
    /// Other apps only ever get a copy: the library keeps its file.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        let takes = drag?.move(to: windowPoint(fromScreen: screenPoint)) ?? false
        // Dropped on a collection the picture just goes; elsewhere it slides back.
        session.animatesToStartingPositionsOnCancelOrFail = !takes
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        cards.values.forEach { $0.setLifted(false) }
        drag?.end(at: operation.isEmpty ? windowPoint(fromScreen: screenPoint) : nil)
    }
}

// MARK: - One card

final class CardLayer: CALayer {
    /// The canvas that puts this card's thumbnails on screen (see
    /// `CardCanvasView.enqueue`). nil = show directly.
    weak var canvas: CardCanvasView?
    /// Rounded, clipped card surface. Scaled on hover (the outer layer
    /// carries the FLIP transform, so the two never fight).
    private let body = CALayer()
    private let image = CALayer()
    private let hoverFill = CALayer()
    /// Native extras: GIF badge, video play icon, web link caption.
    private var extras: [CALayer] = []
    private let gradient = CAGradientLayer()
    /// SwiftUI bitmap of the card content (non-native cards).
    private let raster = CALayer()

    private var look: CardLook?
    private weak var asset: AssetItem?
    private var size: CGSize = .zero
    private var loadedPath: String?
    private var loadedBucket = 0
    private var requested: (path: String, bucket: Int)?
    private var loadTask: Task<Void, Never>?
    private var rasterKey: (CardLook, CGSize, Bool)?
    private var isHovered = false

    override init() {
        super.init()
        commonInit()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func commonInit() {
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        body.cornerCurve = .continuous
        body.masksToBounds = true
        image.contentsGravity = .resizeAspectFill
        image.masksToBounds = true
        gradient.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.72).cgColor]
        // Flipped geometry: y grows downward, as in SwiftUI.
        gradient.startPoint = CGPoint(x: 0.5, y: 0.25)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        raster.contentsGravity = .resize
        addSublayer(body)
        body.addSublayer(image)
        body.addSublayer(raster)
        body.addSublayer(hoverFill)
    }

    func setContentsScale(_ scale: CGFloat) {
        contentsScale = scale
        for layer in [body, image, raster, hoverFill, gradient] + extras { layer.contentsScale = scale }
        extras.forEach { $0.sublayers?.forEach { $0.contentsScale = scale } }
    }

    func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
    }

    // MARK: Geometry

    func setRadius(_ radius: CGFloat) {
        guard body.cornerRadius != radius else { return }
        body.cornerRadius = radius
    }

    /// Sets the real frame (no animation; called inside a disabled transaction).
    func place(_ frame: CGRect) {
        bounds = CGRect(origin: .zero, size: frame.size)
        position = CGPoint(x: frame.midX, y: frame.midY)
        guard frame.size != size else { return }
        size = frame.size
        let rect = CGRect(origin: .zero, size: size)
        body.bounds = rect
        body.position = CGPoint(x: rect.midX, y: rect.midY)
        image.frame = rect
        hoverFill.frame = rect
        gradient.frame = rect
        layoutRing()
        layoutCheck()
        layoutExtras()
    }

    /// FLIP: drawn at `from` now, animated to the real frame. Transform
    /// only, run by the render server.
    func flip(from: CGRect, fadeIn: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        let sx = from.width / size.width
        let sy = from.height / size.height
        let dx = from.midX - position.x
        let dy = from.midY - position.y
        if abs(sx - 1) > 0.001 || abs(sy - 1) > 0.001 || abs(dx) > 0.5 || abs(dy) > 0.5 {
            var start = CATransform3DMakeTranslation(dx, dy, 0)
            start = CATransform3DScale(start, sx, sy, 1)
            let move = CardLayerMotion.spring(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: start)
            move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            add(move, forKey: "flip")
        }
        if fadeIn {
            let fade = CardLayerMotion.spring(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            add(fade, forKey: "appear")
        }
    }

    // MARK: Viewer transition

    /// Pushed out while the viewer opens: moves to `target` and fades.
    func scatter(_ target: CATransform3D) {
        let shown = presentation() ?? self
        removeAnimation(forKey: "flip")
        let move = HeroMotion.spring("transform")
        move.fromValue = NSValue(caTransform3D: shown.transform)
        move.toValue = NSValue(caTransform3D: target)
        transform = target
        add(move, forKey: "scatter")
        let fade = HeroMotion.fade(duration: HeroMotion.fadeOut)
        fade.fromValue = shown.opacity
        fade.toValue = 0
        opacity = 0
        add(fade, forKey: "scatterFade")
    }

    /// Back into place while the viewer closes, from `start` (the pushed-out
    /// spot), or from where it is now when the push-out is still running.
    func gather(from start: CATransform3D) {
        let shown = presentation() ?? self
        let from = animation(forKey: "scatter") != nil ? shown.transform : start
        let move = HeroMotion.spring("transform")
        move.fromValue = NSValue(caTransform3D: from)
        move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        transform = CATransform3DIdentity
        add(move, forKey: "scatter")
        let fade = HeroMotion.fade(duration: HeroMotion.fadeIn)
        // A card that never left (opacity 1, nothing running) fades in from 0.
        let wasOut = animation(forKey: "scatterFade") != nil || opacity < 1
        fade.fromValue = wasOut ? shown.opacity : 0
        fade.toValue = 1
        opacity = 1
        add(fade, forKey: "scatterFade")
    }

    func resetScatter() {
        removeAnimation(forKey: "scatter")
        removeAnimation(forKey: "scatterFade")
        transform = CATransform3DIdentity
        opacity = 1
    }

    /// The thumbnail on screen, for the viewer transition's flying copy.
    var heroContents: CGImage? {
        guard let contents = image.contents,
              CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }

    /// The thumbnail, or the drawing of a card without one.
    var shownContents: CGImage? {
        if let heroContents { return heroContents }
        guard let contents = raster.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }

    // MARK: Content

    func configure(asset: AssetItem, look newLook: CardLook, thumbnail: CGFloat,
                   dark: Bool, themeChanged: Bool, backing: CGFloat) {
        self.asset = asset
        let lookChanged = newLook != look
        if lookChanged || themeChanged {
            body.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.04)
                                         : NSColor.white.withAlphaComponent(0.4)).cgColor
        }
        if lookChanged {
            look = newLook
            buildExtras(for: newLook)
            image.backgroundColor = Self.tint(newLook.tint)?.cgColor
        }
        if newLook.isNative {
            raster.contents = nil
            rasterKey = nil
            loadImage(path: newLook.path, maxSize: thumbnail)
        } else {
            image.contents = nil
            loadedPath = nil
            renderRaster(asset: asset, look: newLook, dark: dark, backing: backing)
        }
        if lookChanged || themeChanged {
            hoverFill.backgroundColor = Self.hoverColor(dark: dark, on: isHovered && !isSelected)
        }
    }

    private var isSelected = false

    // MARK: Selection and hover

    /// Frame just outside a selected card. Made for the first card that needs it.
    private var ring: CALayer?
    /// The circle in the corner: empty under the pointer, checked when selected.
    private var check: CardCheckLayer?

    private var isPicked: Bool { ring.map { !$0.isHidden } ?? false }

    func setPicked(_ picked: Bool, dark: Bool) {
        guard picked || ring != nil else { return }
        let wasPicked = isPicked
        if picked {
            let ring = self.ring ?? makeRing()
            ring.isHidden = false
            CardFrame.around(radius: body.cornerRadius, dark: dark)?.apply(to: ring)
        } else {
            ring?.isHidden = true
        }
        guard picked || wasPicked else { return }
        updateCheck(dark: dark)
    }

    private func makeRing() -> CALayer {
        let ring = CALayer()
        insertSublayer(ring, at: 0)
        self.ring = ring
        layoutRing()
        return ring
    }

    private func layoutRing() {
        guard let ring else { return }
        let rect = CGRect(origin: .zero, size: size)
        ring.bounds = rect.insetBy(dx: -CardStyle.frameWidth, dy: -CardStyle.frameWidth)
        ring.position = CGPoint(x: rect.midX, y: rect.midY)
    }

    /// A point of the canvas on the check (with some room around it).
    func checkContains(_ point: CGPoint) -> Bool {
        let reach = CardStyle.checkSize + 2 * CardStyle.checkInset
        return isHovered || isPicked
            ? CGRect(x: frame.maxX - reach, y: frame.maxY - reach, width: reach, height: reach).contains(point)
            : false
    }

    private func updateCheck(dark: Bool) {
        let isShown = isPicked || isHovered
        if check == nil, isShown {
            let layer = CardCheckLayer()
            layer.setContentsScale(contentsScale)
            body.addSublayer(layer)
            check = layer
            layoutCheck()
        }
        guard let check else { return }
        if isShown { check.show(checked: isPicked, dark: dark) }
        Self.fade(check, to: isShown ? 1 : 0)
    }

    private func layoutCheck() {
        let inset = CardStyle.checkInset + CardStyle.checkSize / 2
        check?.position = CGPoint(x: size.width - inset, y: size.height - inset)
    }

    private static func fade(_ layer: CALayer, to opacity: Float) {
        let shown = layer.animation(forKey: "fade") != nil ? layer.presentation()?.opacity : nil
        let from = shown ?? (layer.superlayer == nil || layer.value(forKey: "wasShown") == nil ? 0 : layer.opacity)
        layer.setValue(true, forKey: "wasShown")
        layer.opacity = opacity
        guard from != opacity, !MotionPreference.isReduced else { return }
        let animation = CardLayerMotion.hover(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = opacity
        layer.add(animation, forKey: "fade")
    }

    /// Being dragged: only a trace of the card stays in its place.
    func setLifted(_ lifted: Bool) { body.opacity = lifted ? 0.35 : 1 }

    func setSelected(_ selected: Bool, dark: Bool) {
        isSelected = selected
        body.borderWidth = 1
        body.borderColor = CardStyle.outline(dark: dark).cgColor
    }

    func setHovered(_ hovered: Bool, dark: Bool, selected: Bool) {
        isHovered = hovered
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverFill.backgroundColor = Self.hoverColor(dark: dark, on: hovered && !selected)
        updateCheck(dark: dark)
        CATransaction.commit()
    }

    private static func hoverColor(dark: Bool, on: Bool) -> CGColor {
        guard on else { return NSColor.clear.cgColor }
        return (dark ? NSColor.white.withAlphaComponent(0.04) : NSColor.black.withAlphaComponent(0.02)).cgColor
    }

    private static func tint(_ hex: String?) -> NSColor? {
        guard let hex, let rgb = ColorIndex.parseHex(hex) else { return nil }
        return NSColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.85)
    }

    // MARK: Thumbnail

    /// Same policy as `CachedImageView`: any cached size shows at once, a
    /// sharper one is fetched quietly; a different path clears first.
    private func loadImage(path: String, maxSize: CGFloat) {
        let wanted = ImageCache.bucket(for: maxSize)
        if path == loadedPath, loadedBucket >= wanted { return }
        if let requested, requested.path == path, requested.bucket >= wanted { return }
        if path != loadedPath {
            canvas?.dropPending(self)
            image.contents = nil
            loadedPath = nil
            loadedBucket = 0
        }
        cancelLoad()
        requested = nil

        if let cached = Self.bestCached(path: path, wanted: wanted) {
            show(cached.image, path: path, bucket: cached.bucket, fade: false)
            if cached.bucket >= wanted { return }
        }
        requested = (path, wanted)
        loadTask = Task { @MainActor [weak self] in
            let loaded = await ImageCache.shared.thumbnail(for: path, maxSize: maxSize)
            guard let self, !Task.isCancelled, self.requested?.path == path else { return }
            self.requested = nil
            guard let loaded else { return }
            self.show(loaded, path: path, bucket: wanted, fade: self.image.contents == nil)
        }
    }

    /// Records the thumbnail as this card's and hands it to the canvas, which
    /// puts it on screen now or within a few frames (`present`).
    private func show(_ nsImage: NSImage, path: String, bucket: Int, fade: Bool) {
        loadedPath = path
        loadedBucket = bucket
        if let canvas {
            canvas.enqueue(self, image: nsImage, path: path, fade: fade)
        } else {
            present(nsImage, path: path, fade: fade)
        }
    }

    /// Sets the thumbnail as contents. A late image fades in only when the
    /// card is empty and on screen (one still below the fold just has it).
    func present(_ nsImage: NSImage, path: String, fade wantsFade: Bool) {
        guard path == loadedPath else { return }
        ScrollProbe.note(.thumb)
        let fade = wantsFade && image.contents == nil && isOnScreen
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if fade {
            let t = CATransition()
            t.type = .fade
            t.duration = 0.18
            image.add(t, forKey: "contents")
        }
        image.contents = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? nsImage
        image.backgroundColor = nil
        CATransaction.commit()
    }

    private var isOnScreen: Bool {
        guard let canvas else { return true }
        return canvas.visibleRect.intersects(frame)
    }

    static func bestCached(path: String, wanted: Int) -> (image: NSImage, bucket: Int)? {
        if let full = ImageCache.shared.cachedFullImage(for: path) { return (full, Int.max) }
        for bucket in ImageCache.thumbnailBuckets.reversed() where bucket >= wanted {
            if let image = ImageCache.shared.cachedThumbnail(for: path, maxSize: CGFloat(bucket)) {
                return (image, bucket)
            }
        }
        for bucket in ImageCache.thumbnailBuckets.reversed() where bucket < wanted {
            if let image = ImageCache.shared.cachedThumbnail(for: path, maxSize: CGFloat(bucket)) {
                return (image, bucket)
            }
        }
        return nil
    }

    // MARK: Native extras

    private func buildExtras(for look: CardLook) {
        extras.forEach { $0.removeFromSuperlayer() }
        extras = []
        switch look.type {
        case .gif:
            extras = [Self.badge("GIF")]
        case .video:
            if let play = Self.playIcon() { extras = [play] }
        case .webLink where !look.path.isEmpty:
            var layers: [CALayer] = [gradient]
            if let host = URL(string: look.sourceURL)?.host, !host.isEmpty {
                layers.append(Self.text(host, size: 9, weight: .medium, color: NSColor.white.withAlphaComponent(0.65), lines: 1))
            }
            layers.append(Self.text(look.title, size: 13, weight: .bold, color: .white, lines: 2))
            extras = layers
        case .webLink where look.isCapturing:
            extras = [Self.spinner()]
        default:
            break
        }
        for layer in extras { body.insertSublayer(layer, below: hoverFill) }
        setContentsScale(contentsScale)
        layoutExtras()
    }

    private func layoutExtras() {
        guard let look, size.width > 0 else { return }
        switch look.type {
        case .gif:
            if let badge = extras.first {
                badge.frame.origin = CGPoint(x: 8, y: 8)
            }
        case .video:
            if let play = extras.first {
                // The lower right corner belongs to the check.
                play.frame.origin = CGPoint(x: 8, y: 8)
            }
        case .webLink:
            // Bottom-up: title, then the host above it.
            var bottom = size.height - 12
            let width = size.width - 24
            for layer in extras.reversed() where layer is CATextLayer {
                guard let text = layer as? CATextLayer, let string = text.string as? NSAttributedString else { continue }
                let lines = text.isWrapped ? 2 : 1
                let height = Self.textHeight(string, width: width, lines: lines)
                text.frame = CGRect(x: 12, y: bottom - height, width: width, height: height)
                bottom -= height + 3
            }
        default:
            break
        }
    }

    private static func spinner() -> CALayer {
        let size: CGFloat = 18
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        func ring(from start: CGFloat, to end: CGFloat, opacity: CGFloat) -> CAShapeLayer {
            let ring = CAShapeLayer()
            ring.frame = bounds
            ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
            ring.strokeStart = start
            ring.strokeEnd = end
            ring.fillColor = nil
            ring.strokeColor = NSColor.gray.withAlphaComponent(opacity).cgColor
            ring.lineWidth = 2
            ring.lineCap = .round
            return ring
        }
        let layer = CALayer()
        layer.frame = bounds.offsetBy(dx: 16, dy: 16)
        layer.addSublayer(ring(from: 0, to: 1, opacity: 0.3))
        layer.addSublayer(ring(from: 0, to: 0.28, opacity: 1))
        if !MotionPreference.isReduced {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.toValue = 2 * CGFloat.pi
            turn.duration = 0.9
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            layer.add(turn, forKey: "turn")
        }
        return layer
    }

    private static func badge(_ label: String) -> CALayer {
        let font = NSFont.systemFont(ofSize: 8, weight: .bold)
        let string = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = string.size()
        let text = CATextLayer()
        text.string = string
        text.frame = CGRect(x: 5, y: 2, width: ceil(size.width), height: ceil(size.height))
        let back = CALayer()
        back.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
        back.cornerRadius = 3
        back.cornerCurve = .continuous
        back.frame = CGRect(x: 0, y: 0, width: ceil(size.width) + 10, height: ceil(size.height) + 4)
        back.addSublayer(text)
        return back
    }

    private static let playImage: CGImage? = {
        let config = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
            .applying(.init(paletteColors: [NSColor.white.withAlphaComponent(0.85)]))
        guard let symbol = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        var rect = CGRect(origin: .zero, size: symbol.size)
        let scaled = NSImage(size: symbol.size, flipped: false) { r in
            symbol.draw(in: r)
            return true
        }
        rect.size = CGSize(width: symbol.size.width * 2, height: symbol.size.height * 2)
        return scaled.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: 2)])
    }()

    private static func playIcon() -> CALayer? {
        guard let image = playImage else { return nil }
        let layer = CALayer()
        layer.contents = image
        layer.contentsGravity = .resizeAspect
        layer.frame = CGRect(x: 0, y: 0, width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
        return layer
    }

    private static func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, lines: Int) -> CATextLayer {
        let layer = CATextLayer()
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        layer.string = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: style
        ])
        layer.isWrapped = lines > 1
        layer.truncationMode = .end
        return layer
    }

    private static func textHeight(_ string: NSAttributedString, width: CGFloat, lines: Int) -> CGFloat {
        let font = string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 12)
        let line = ceil(font.ascender - font.descender + font.leading)
        guard lines > 1 else { return line }
        let rect = string.boundingRect(with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
        return min(ceil(rect.height), line * CGFloat(lines))
    }

    // MARK: SwiftUI bitmap (non-native cards)

    static func drawing(of asset: AssetItem, size: CGSize, dark: Bool, backing: CGFloat) -> CGImage? {
        let view = AssetCardView(asset: asset)
            .frame(width: size.width, height: size.height, alignment: .top)
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = backing
        return renderer.cgImage
    }

    private func renderRaster(asset: AssetItem, look: CardLook, dark: Bool, backing: CGFloat) {
        if let key = rasterKey, key.0 == look, key.1 == size, key.2 == dark { return }
        guard size.width > 0, size.height > 0 else { return }
        guard let cgImage = ScrollProbe.measure(.raster, { Self.drawing(of: asset, size: size, dark: dark, backing: backing) })
        else { return }
        raster.frame = CGRect(origin: .zero, size: size)
        raster.contentsScale = backing
        raster.contents = cgImage
        rasterKey = (look, size, dark)
    }
}

// MARK: - Check

/// The circle in the corner of a card.
private final class CardCheckLayer: CALayer {
    private let mark = CAShapeLayer()

    override init() {
        super.init()
        bounds = CGRect(x: 0, y: 0, width: CardStyle.checkSize, height: CardStyle.checkSize)
        cornerRadius = CardStyle.checkSize / 2
        borderWidth = 1.5
        borderColor = .white
        shadowOffset = CGSize(width: 0, height: 2)
        shadowRadius = 3
        shadowOpacity = 0.25
        shadowPath = CGPath(ellipseIn: bounds, transform: nil)

        // "M5 12.5l4.5 4.5L19 7" in a 24 pt box, drawn 12 pt large.
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 5, y: 12.5), CGPoint(x: 9.5, y: 17), CGPoint(x: 19, y: 7)])
        mark.path = path
        mark.fillColor = nil
        mark.strokeColor = .white
        mark.lineWidth = 3.2
        mark.lineCap = .round
        mark.lineJoin = .round
        mark.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        mark.position = CGPoint(x: bounds.midX, y: bounds.midY)
        mark.setAffineTransform(CGAffineTransform(scaleX: 0.5, y: 0.5))
        addSublayer(mark)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setContentsScale(_ scale: CGFloat) {
        contentsScale = scale
        mark.contentsScale = scale * 2
    }

    func show(checked: Bool, dark: Bool) {
        let pops = checked && mark.isHidden && superlayer != nil && !MotionPreference.isReduced
        mark.isHidden = !checked
        backgroundColor = checked ? CardStyle.selection(dark: dark).cgColor
                                  : NSColor.black.withAlphaComponent(0.18).cgColor
        mark.strokeColor = checked ? CardStyle.onSelection(dark: dark).cgColor : .white
        guard pops else { return }
        let pop = CABasicAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.6
        pop.toValue = 1
        pop.duration = 0.14
        pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.3)
        add(pop, forKey: "pop")
    }
}
