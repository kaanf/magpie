//
//  CutoutStage.swift
//  Magpie
//
//  The open picture while its background is removed. Core Animation draws it,
//  like the viewer's own image (ViewerLayers): the new background and the cut
//  subject are layers, so the sweep, another color and the brush only change
//  what the GPU puts together.
//

import AppKit
import QuartzCore
import SwiftUI

struct CutoutStage: NSViewRepresentable {
    /// What decides how it looks. A value, read in the viewer's body: read from
    /// the session in `updateNSView`, a change could go unnoticed.
    struct Look: Equatable {
        let background: CutoutBackground
        let isComparing: Bool
        /// The faint original, to see what could be kept.
        let showsGhost: Bool
        /// nil: not brushing.
        let brush: CGFloat?

        init(_ session: CutoutSession) {
            let isBrushing = session.phase == .touchUp
            background = session.background
            isComparing = session.isComparing
            showsGhost = isBrushing && session.tool == .keep
            brush = isBrushing ? session.brushDiameter : nil
        }
    }

    let session: CutoutSession
    let look: Look
    let zoom: CGFloat
    let offset: CGSize
    /// As in `ViewerImageLayer`.
    let fitWidth: CGFloat?
    /// `isOver`: the fingers left the trackpad.
    let onMagnify: (_ by: CGFloat, _ isOver: Bool) -> Void
    let onPan: (CGSize, _ isOver: Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> CutoutStageView { CutoutStageView(session: session) }

    func updateNSView(_ view: CutoutStageView, context: Context) {
        view.onMagnify = onMagnify
        view.onPan = onPan
        view.update(look, zoom: zoom, offset: offset, fitWidth: fitWidth, dark: colorScheme == .dark,
                    animated: context.transaction.animation != nil && !context.transaction.disablesAnimations)
    }
}

final class CutoutStageView: NSView {
    var onMagnify: (CGFloat, Bool) -> Void = { _, _ in }
    var onPan: (CGSize, Bool) -> Void = { _, _ in }

    private let session: CutoutSession
    /// Zoom and pan. Holds the shadow and the clipped picture.
    private let frameLayer = CALayer()
    private let shadowLayer = CALayer()
    private let picture = CALayer()
    private let original = CALayer()
    /// Everything the original is compared with.
    private let cut = CALayer()
    private let backing = CALayer()
    private let ghost = CALayer()
    private let subject = CALayer()
    private let subjectMask = CALayer()

    private var shadowMargin: CGFloat = 0
    private var dark: Bool?
    private var background: CutoutBackground?
    private var zoom: CGFloat = 1
    private var offset: CGSize = .zero
    private var fitWidth: CGFloat?
    private var hasSwept = false
    private var melt: CutoutMelt?
    private var brush: CGFloat?
    private var cursor: (diameter: CGFloat, cursor: NSCursor)?
    private var showsRing = false

    // The stroke under way, in mask pixels.
    private var pressed: NSPoint?
    private var last: CGPoint?
    private var isBrushing = false

    init(session: CutoutSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        picture.cornerRadius = CardStyle.viewerRadius
        picture.cornerCurve = .continuous
        picture.masksToBounds = true
        for layer in [original, subject, subjectMask, ghost] {
            layer.contentsGravity = .resize
            layer.minificationFilter = .trilinear
        }
        subject.mask = subjectMask
        [backing, ghost, subject].forEach(cut.addSublayer)
        [original, cut].forEach(picture.addSublayer)
        [shadowLayer, picture].forEach(frameLayer.addSublayer)
        layer?.addSublayer(frameLayer)

        original.contents = session.source?.preview
        ghost.contents = session.source?.preview
        subject.contents = session.picture
        subjectMask.contents = session.mask?.image
        // The viewer's image below has one already.
        shadowLayer.isHidden = session.edited == nil
        // Nothing is cleared before the sweep.
        if session.sweeps { cut.isHidden = true }
        session.stage = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        session.phase == .touchUp ? super.hitTest(point) : nil
    }

    // MARK: - Content

    func showMask() {
        quietly { subjectMask.contents = session.mask?.image }
    }

    func show(picture: CGImage) {
        quietly { subject.contents = picture }
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    func update(_ look: CutoutStage.Look, zoom: CGFloat, offset: CGSize, fitWidth: CGFloat?, dark: Bool, animated: Bool) {
        brush = look.brush
        self.zoom = zoom
        self.offset = offset
        self.fitWidth = fitWidth
        let isNewTheme = dark != self.dark
        self.dark = dark
        if isNewTheme, let soft = SoftShadow.viewer(dark: dark) {
            quietly { soft.apply(to: shadowLayer) }
            shadowMargin = soft.margin
        }
        if isNewTheme || background != look.background {
            let isFirst = background == nil
            background = look.background
            quietly { backing.backgroundColor = color(of: look.background, dark: dark) }
            if !isFirst {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.18
                backing.add(fade, forKey: "color")
            }
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        cut.opacity = look.isComparing ? 0 : 1
        // Only here one has to see what could be kept.
        ghost.opacity = look.showsGhost ? 0.32 : 0
        CATransaction.commit()
        relayout(animated: animated)
        // After SwiftUI has put the view in place.
        DispatchQueue.main.async { [weak self] in self?.updateCursor() }
    }

    private func color(of background: CutoutBackground, dark: Bool) -> CGColor {
        switch background {
        case .transparent: NSColor(patternImage: Self.checkers(dark: dark)).cgColor
        case .color(let hex): NSColor(Color(hex: hex)).cgColor
        }
    }

    private static func checkers(dark: Bool) -> NSImage {
        let side: CGFloat = 12
        let (first, second) = dark ? (NSColor(white: 0.17, alpha: 1), NSColor(white: 0.135, alpha: 1))
            : (NSColor(white: 0.915, alpha: 1), NSColor(white: 0.985, alpha: 1))
        return NSImage(size: NSSize(width: side * 2, height: side * 2), flipped: false) { rect in
            second.setFill()
            rect.fill()
            first.setFill()
            NSRect(x: 0, y: 0, width: side, height: side).fill()
            NSRect(x: side, y: side, width: side, height: side).fill()
            return true
        }
    }

    // MARK: - Layout

    /// SwiftUI lays this view out before it is in the window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            relayout(animated: false)
        } else {
            melt?.stop()
            melt = nil
            if showsRing { NSCursor.arrow.set() }
            showsRing = false
        }
    }

    override func layout() {
        super.layout()
        relayout(animated: false)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    private func relayout(animated: Bool) {
        let width = fitWidth.flatMap { $0 > 0 ? $0 : nil } ?? bounds.width
        guard let size = session.source?.size ?? original.contents.map({ _ in picture.bounds.size }),
              size.width > 0, size.height > 0, width > 0, bounds.height > 0 else { return }
        let scale = min(width / size.width, bounds.height / size.height)
        let fit = CGSize(width: size.width * scale, height: size.height * scale)
        let box = CGRect(origin: .zero, size: fit)

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.34)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1))
        } else {
            CATransaction.setDisableActions(true)
        }
        frameLayer.bounds = box
        frameLayer.position = CGPoint(x: width / 2, y: bounds.midY)
        frameLayer.transform = CATransform3DConcat(CATransform3DMakeScale(zoom, zoom, 1),
                                                   CATransform3DMakeTranslation(offset.width, offset.height, 0))
        shadowLayer.frame = box.insetBy(dx: -shadowMargin, dy: -shadowMargin)
        for layer in [picture, original, cut, backing, ghost, subject, subjectMask] { layer.frame = box }
        melt?.layer.frame = box
        CATransaction.commit()
        sweepIfNeeded(over: fit)
    }

    // MARK: - Sweep

    /// The old background melts into fog behind the subject.
    private func sweepIfNeeded(over size: CGSize) {
        guard !hasSwept, window != nil else { return }
        hasSwept = true
        guard session.sweeps else { return }
        quietly {
            cut.isHidden = false
            guard let pictures = session.melt,
                  let melt = CutoutMelt(pictures, size: size, isDark: dark ?? false, onEnd: { [weak self] in self?.melt = nil })
            else { return }
            melt.layer.frame = CGRect(origin: .zero, size: size)
            cut.insertSublayer(melt.layer, below: subject)
            self.melt = melt
            melt.start(in: self)
            subject.add(CutoutMelt.rise, forKey: "rise")
        }
    }

    // MARK: - Brush

    // Not cursor rects: those of a view that has just come up are often not
    // taken over until the mouse has left the window once.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { updateCursor() }
    override func mouseMoved(with event: NSEvent) { updateCursor() }
    override func cursorUpdate(with event: NSEvent) { updateCursor() }
    override func mouseExited(with event: NSEvent) { updateCursor() }

    /// The ring over the picture, the arrow over the menu and everywhere else.
    private func updateCursor() {
        guard let diameter = brush, let window, window.isKeyWindow, isUnderMouse(in: window) else {
            if showsRing { NSCursor.arrow.set() }
            showsRing = false
            return
        }
        if cursor?.diameter != diameter { cursor = (diameter, Self.ring(diameter)) }
        cursor?.cursor.set()
        showsRing = true
    }

    private func isUnderMouse(in window: NSWindow) -> Bool {
        guard let content = window.contentView, let frame = content.superview else { return false }
        return content.hitTest(frame.convert(window.mouseLocationOutsideOfEventStream, from: nil)) === self
    }

    /// The size of the brush, readable on any picture.
    private static func ring(_ diameter: CGFloat) -> NSCursor {
        let side = diameter + 4
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            NSColor.white.setStroke()
            circle.lineWidth = 3.5
            circle.stroke()
            NSColor.black.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }

    /// Mask pixels per point on screen.
    private var maskScale: CGFloat {
        guard let mask = session.mask, frameLayer.bounds.width > 0 else { return 1 }
        return mask.size.width / (frameLayer.bounds.width * zoom)
    }

    private func maskPoint(_ point: NSPoint) -> CGPoint {
        guard let mask = session.mask, frameLayer.bounds.width > 0, let layer else { return .zero }
        let local = frameLayer.convert(point, from: layer)
        return CGPoint(x: local.x / frameLayer.bounds.width * mask.size.width, y: local.y / frameLayer.bounds.height * mask.size.height)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard session.phase == .touchUp else { return }
        pressed = convert(event.locationInWindow, from: nil)
        isBrushing = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed, session.phase == .touchUp else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !isBrushing {
            // A click may tremble a little.
            guard hypot(point.x - pressed.x, point.y - pressed.y) > 3 else { return }
            isBrushing = true
            session.beginStroke()
            last = maskPoint(pressed)
        }
        let next = maskPoint(point)
        session.stroke(from: last ?? next, to: next, diameter: session.brushDiameter * maskScale)
        last = next
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        self.pressed = nil
        last = nil
        if isBrushing { session.endStroke() } else { session.click(at: maskPoint(pressed)) }
        isBrushing = false
    }

    override func magnify(with event: NSEvent) {
        onMagnify(event.magnification, event.phase == .ended || event.phase == .cancelled)
    }

    /// Dragging paints, so two fingers move the zoomed picture.
    override func scrollWheel(with event: NSEvent) {
        guard zoom > 1 else { return }
        onPan(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY),
              event.phase == .ended || event.phase == .cancelled)
    }

    #if DEBUG
    /// A mouse drag (or click) sent through the window; points in shares of the picture.
    func debugDrag(from start: CGPoint, to end: CGPoint) {
        guard let window, let layer else { return }
        let size = frameLayer.bounds.size
        func send(_ type: NSEvent.EventType, _ part: CGFloat) {
            let local = CGPoint(x: (start.x + (end.x - start.x) * part) * size.width, y: (start.y + (end.y - start.y) * part) * size.height)
            let point = convert(frameLayer.convert(local, to: layer), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            window.sendEvent(event)
        }
        send(.leftMouseDown, 0)
        if start != end { for step in 1...12 { send(.leftMouseDragged, CGFloat(step) / 12) } }
        send(.leftMouseUp, 1)
    }
    #endif
}
