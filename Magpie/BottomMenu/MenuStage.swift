//
//  MenuStage.swift
//  Magpie
//
//  The bottom menu's frosted capsule, and the stage on which it changes. For a
//  wave (MenuWave) it takes pictures of the old and the new content, works out
//  the whole movement at once and hands it to Core Animation: the system plays
//  it, however busy the app is. The real content is built below meanwhile, all
//  but invisible, and takes over at the end.
//
//  Nothing here is drawn while the menu stretches: SwiftUI drew shadow and
//  glass again for every new width, and each drawing waited 5–28 ms for the
//  window server (Instruments, Animation Hitches).
//

import SwiftUI

struct MenuStage: NSViewRepresentable {
    let change: MenuChange
    /// Runs that are over: of the text, which is ready first, and of the rest.
    let textRun: Int
    let doneRun: Int
    let onStart: (Int) -> Void
    let onText: (Int) -> Void
    let onDone: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> MenuStageView { MenuStageView() }

    func updateNSView(_ view: MenuStageView, context: Context) {
        view.onStart = onStart
        view.onText = onText
        view.onDone = onDone
        view.isDark = colorScheme == .dark
        view.show(change, textRun: textRun, doneRun: doneRun)
    }
}

final class MenuStageView: NSView {
    var isDark: Bool? { didSet { if isDark != oldValue { applyColors(); prepareSoon() } } }
    var onStart: (Int) -> Void = { _ in }
    var onText: (Int) -> Void = { _ in }
    var onDone: (Int) -> Void = { _ in }

    /// Everything stands in here, around its centre: this view gets its new size
    /// in the middle of the movement.
    private let root = NSView()
    private static let rootWidth: CGFloat = 1200
    private let shadowLayer = CALayer()
    /// Cuts the blur to the capsule; its bounds stretch, what is in it doesn't.
    private let capsule = NSView()
    private let blur = NSVisualEffectView()
    private let tint = NSView()
    private let glass = CALayer()
    private let actors = NSView()
    private var textActor: CALayer?
    private var shadowPicture: SoftShadow?

    private var change: MenuChange?
    private var run = 0
    /// To be played in the coming layout, outside SwiftUI's update.
    private var isPending = false
    private var isPlaying = false
    private var started: CFTimeInterval = 0
    private var placedWidth: CGFloat = 0
    private var keyMonitor: Any?

    private static let spring = Spring(response: 0.6, dampingRatio: 0.9)
    private static let duration = 0.72
    /// The text stands still and sharp from here on.
    private static let textDuration = 0.36
    private static let steps = 90

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        root.wantsLayer = true
        addSubview(root)
        root.layer?.addSublayer(shadowLayer)
        blur.material = .popover
        blur.blendingMode = .withinWindow
        blur.state = .active
        for view in [capsule, blur, tint, actors] { view.wantsLayer = true }
        capsule.layer?.masksToBounds = true
        capsule.addSubview(blur)
        capsule.addSubview(tint)
        root.addSubview(capsule)
        glass.isHidden = true
        tint.layer?.addSublayer(glass)
        root.addSubview(actors)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Clicks belong to the buttons above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopKeyMonitor() }
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
    }

    func show(_ change: MenuChange, textRun: Int, doneRun: Int) {
        if self.change !== change {
            self.change = change
            change.onNewLook = { [weak self] in self?.prepareSoon() }
            prepareSoon()
        }
        if change.run != run {
            run = change.run
            isPending = change.isWave
            if !change.isWave { clear() }
            needsLayout = true
        } else if isPlaying {
            if doneRun == run { clear(); prepareSoon() } else if textRun == run { removeText() }
        }
    }

    override func layout() {
        super.layout()
        withoutActions {
            root.frame = CGRect(x: bounds.midX - Self.rootWidth / 2, y: 0, width: Self.rootWidth, height: bounds.height)
        }
        if isPending, bounds.width > 0 {
            isPending = false
            play()
        } else if !isPlaying {
            place(width: bounds.width, widest: bounds.width)
        }
    }

    // MARK: - At rest

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func place(width: CGFloat, widest: CGFloat) {
        placedWidth = width
        let frame = CGRect(x: (Self.rootWidth - width) / 2, y: 0, width: width, height: bounds.height)
        withoutActions {
            capsule.frame = frame
            capsule.layer?.cornerRadius = bounds.height / 2
            // Centred on the capsule, and wide enough for all of the movement.
            let content = CGRect(x: (width - widest) / 2, y: 0, width: widest, height: bounds.height)
            blur.frame = content
            tint.frame = content
            actors.frame = root.bounds
            if let shadowPicture { shadowLayer.frame = shadowPicture.frame(around: frame) }
        }
    }

    private func applyColors() {
        let isDark = isDark ?? false
        shadowPicture = .menu(dark: isDark)
        withoutActions {
            shadowPicture?.apply(to: shadowLayer)
            (isDark ? GlassEdgePicture.dark : .light)?.apply(to: glass)
            NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                tint.layer?.backgroundColor = NSColor(MagpieTheme.floating).withAlphaComponent(FloatingMetrics.tint).cgColor
            }
        }
        needsLayout = true
    }

    private func clear() {
        isPlaying = false
        stopKeyMonitor()
        withoutActions {
            actors.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            textActor = nil
            glass.removeAllAnimations()
            glass.isHidden = true
            shadowLayer.removeAnimation(forKey: "wave")
            capsule.layer?.removeAnimation(forKey: "wave")
            capsule.layer?.removeAnimation(forKey: "wave.x")
        }
        needsLayout = true
    }

    private func removeText() {
        stopKeyMonitor()
        withoutActions { textActor?.removeFromSuperlayer() }
        textActor = nil
    }

    // MARK: - Pictures

    /// The latest ones, newest last. Taking them costs a frame or two, so it
    /// happens while the menu rests and not at the click.
    private var pictures: [(key: PictureKey, picture: MenuPicture)] = []
    private var preparation: Task<Void, Never>?

    private struct PictureKey: Equatable, Sendable {
        var look: String
        var text: String
        var width: CGFloat
        var isDark: Bool
        var scale: CGFloat
    }

    /// Of the room there is, a field takes what it needs.
    private var room: CGFloat {
        max(placedWidth, (window?.contentView?.bounds.width ?? bounds.width) / UserDefaultsZoom.value - 32)
    }

    private func key(of state: MenuChange.State, width: CGFloat) -> PictureKey {
        PictureKey(look: state.look, text: state.text,
                   width: state.content.isField ? min(width, SearchField.width).rounded() : 0,
                   isDark: isDark ?? false, scale: (window?.backingScaleFactor ?? 2) * UserDefaultsZoom.value)
    }

    private func shot(of state: MenuChange.State, width: CGFloat, for key: PictureKey) -> MenuPicture.Shot? {
        MenuPicture.shot(of: state, width: state.content.isField ? key.width : width, isDark: key.isDark, scale: key.scale)
    }

    private func keep(_ picture: MenuPicture, for key: PictureKey) {
        guard !key.look.isEmpty else { return }
        pictures.removeAll { $0.key == key }
        pictures.append((key, picture))
        if pictures.count > 8 { pictures.removeFirst() }
    }

    /// Ready, or taken now.
    private func picture(of state: MenuChange.State, width: CGFloat) -> MenuPicture? {
        let key = key(of: state, width: width)
        if !key.look.isEmpty, let ready = pictures.first(where: { $0.key == key }) { return ready.picture }
        guard let shot = shot(of: state, width: width, for: key) else { return nil }
        let picture = MenuPicture(shot)
        keep(picture, for: key)
        return picture
    }

    /// Once nothing has changed for a moment: not at every letter, and not
    /// while a page is changing.
    private func prepareSoon() {
        preparation?.cancel()
        guard !MotionPreference.isReduced else { return }
        preparation = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, let change, let now = change.now else { return }
            for state in [now] + change.upcoming() where !state.look.isEmpty {
                guard !isPlaying, !isPending, window != nil else { return }
                let width = state.content == now.content && state.content.isField ? placedWidth : room
                let key = key(of: state, width: width)
                if pictures.contains(where: { $0.key == key }) { continue }
                guard let shot = shot(of: state, width: width, for: key) else { continue }
                let picture = await Task.detached(priority: .utility) { MenuPicture(shot) }.value
                keep(picture, for: key)
                // One at a time, so that none of them costs more than a frame.
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
            }
        }
    }

    // MARK: - The wave

    private func play() {
        guard let change, let before = change.before, let now = change.now else { return }
        // Turned round halfway: it starts from the width on screen, and what
        // was only half there leaves from there.
        var fromWidth = placedWidth
        var presence: CGFloat = 1
        if isPlaying {
            fromWidth = capsule.layer?.presentation()?.bounds.width ?? placedWidth
            presence = MenuWave.smooth(Self.progress(at: CACurrentMediaTime() - started) * 1.2)
        }
        clear()
        let room = room
        guard fromWidth > 0,
              let old = picture(of: before, width: before.content.isField ? placedWidth : room),
              let new = picture(of: now, width: room)
        else {
            let run = run
            DispatchQueue.main.async { [weak self] in self?.onDone(run) }
            return
        }
        let toWidth = new.size.width

        let opens = now.content.isField
        let field = opens ? now.content : before.content
        let places = opens ? before.content : now.content
        let placesWidth = (opens ? old : new).size.width
        let origin = places == .places ? Self.origin(of: field, width: placesWidth) : 0
        let kind: MenuWave.Kind = opens ? .open(origin: origin, from: fromWidth) : .close(origin: origin, to: toWidth)

        isPlaying = true
        started = CACurrentMediaTime()
        place(width: toWidth, widest: max(fromWidth, toWidth))
        withoutActions {
            stretch(from: fromWidth, to: toWidth)
            if opens { runGlass(origin: origin) }
            add(old, kind: kind, isLeaving: true, presence: presence)
            add(new, kind: kind, isLeaving: false, presence: 1)
        }
        let run = run
        // Two frames later: at once, it still came before the first picture was sent.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            guard let self, self.run == run else { return }
            onStart(run)
        }
        if opens {
            startKeyMonitor(run)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.textDuration) { [weak self] in
                guard let self, self.run == run, isPlaying else { return }
                onText(run)
            }
        }
        finish(run, after: Self.duration)
    }

    /// Search and Add are the last two icons.
    private static func origin(of field: MenuContent, width: CGFloat) -> CGFloat {
        let add = width / 2 - 6 - FloatingMetrics.height / 2
        return field == .create ? add : add - FloatingMetrics.height
    }

    private func finish(_ run: Int, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.run == run else { return }
            onDone(run)
        }
    }

    private static func progress(at time: Double) -> CGFloat {
        guard time < duration else { return 1 }
        // Ends exactly at 1.
        return spring.value(target: 1.0, time: max(0, time)) / spring.value(target: 1.0, time: duration)
    }

    private static let progresses = (0...steps).map { progress(at: duration * Double($0) / Double(steps)) }

    /// The whole movement of one property, worked out beforehand.
    private func animate(_ layer: CALayer?, _ keyPath: String, key: String? = nil, _ value: (CGFloat) -> Any) {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = Self.progresses.map(value)
        animation.duration = Self.duration
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        layer?.add(animation, forKey: key ?? keyPath)
    }

    private func stretch(from: CGFloat, to: CGFloat) {
        func width(_ p: CGFloat) -> CGFloat { from + (to - from) * p }
        let height = bounds.height
        animate(capsule.layer, "bounds", key: "wave") { p in
            NSValue(rect: CGRect(x: (to - width(p)) / 2, y: 0, width: width(p), height: height))
        }
        // AppKit anchors a view's layer at its corner: it has to move, too.
        let anchor = capsule.layer?.anchorPoint.x ?? 0
        animate(capsule.layer, "position.x", key: "wave.x") { p in (Self.rootWidth - width(p)) / 2 + anchor * width(p) }
        if let shadowPicture {
            animate(shadowLayer, "bounds", key: "wave") { p in
                let frame = shadowPicture.frame(around: CGRect(x: 0, y: 0, width: width(p), height: height))
                return NSValue(rect: CGRect(origin: .zero, size: frame.size))
            }
        }
    }

    private func runGlass(origin: CGFloat) {
        let full = GlassEdgePicture.height / 2
        let margin = GlassEdgePicture.margin
        glass.isHidden = false
        glass.opacity = 0
        glass.position = CGPoint(x: tint.bounds.midX + origin, y: tint.bounds.midY)
        // Born as a circle, then taller than the menu: only its curved ends show.
        animate(glass, "bounds") { p in
            NSValue(rect: CGRect(x: 0, y: 0, width: 2 * (max(MenuWave.radius(at: p), full) + margin), height: 2 * (full + margin)))
        }
        animate(glass, "transform.scale") { p in max(min(MenuWave.radius(at: p) / full, 1), 0.01) }
        animate(glass, "opacity") { p in MenuWave.smooth(p * 8) * (1 - MenuWave.smooth((p - 0.45) / 0.45)) }
    }

    private func add(_ picture: MenuPicture, kind: MenuWave.Kind, isLeaving: Bool, presence: CGFloat) {
        for piece in picture.pieces {
            func look(_ p: CGFloat) -> MenuWave.Look {
                let wave = MenuWave(kind: kind, progress: isLeaving ? 1 - p : p, isLeaving: isLeaving)
                return piece.isText ? wave.textLook : wave.look(at: piece.x, width: picture.size.width)
            }
            let actor = CALayer()
            actor.bounds.size = piece.size
            actor.position = CGPoint(x: Self.rootWidth / 2 + piece.x, y: bounds.midY + piece.y)
            for (index, image) in piece.images.enumerated() {
                let layer = CALayer()
                layer.contents = image.image
                layer.bounds.size = image.size
                layer.position = CGPoint(x: piece.size.width / 2, y: piece.size.height / 2)
                actor.addSublayer(layer)
                animate(layer, "opacity") { p in
                    let look = look(p)
                    return look.opacity * presence * MenuPicture.weight(of: index, blur: look.blur)
                }
            }
            if piece.isText {
                if case .open(let origin, _) = kind, !isLeaving { uncover(actor, piece: piece, origin: origin) }
            } else {
                let x = actor.position.x
                animate(actor, "position.x") { p in x + look(p).offset }
                animate(actor, "transform.scale") { p in look(p).scale }
            }
            actors.layer?.addSublayer(actor)
            if piece.isText, !isLeaving { textActor = actor }
        }
    }

    /// One soft-sided strip that slides off the text, from the origin to the left.
    private func uncover(_ actor: CALayer, piece: MenuPicture.Piece, origin: CGFloat) {
        let soft = MenuWave.softness
        let strip = CAGradientLayer()
        let width = soft + piece.size.width + 400
        strip.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1)]
        strip.startPoint = CGPoint(x: 0, y: 0.5)
        strip.endPoint = CGPoint(x: soft / width, y: 0.5)
        strip.anchorPoint = CGPoint(x: 0, y: 0.5)
        strip.bounds.size = CGSize(width: width, height: piece.size.height + 60)
        strip.position.y = piece.size.height / 2
        let start = piece.size.width / 2 - piece.x + origin
        animate(strip, "position.x") { p in max(start - MenuWave.radius(at: p), -soft - 30) }
        actor.mask = strip
    }

    // MARK: - Typing

    /// Whoever types at once sees the real field at once.
    private func startKeyMonitor(_ run: Int) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if let self, self.run == run, event.keyCode != 53 { onText(run) }
            return event
        }
    }

    private func stopKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

private enum UserDefaultsZoom {
    static var value: CGFloat {
        let zoom = UserDefaults.standard.double(forKey: "uiZoom")
        return zoom > 0 ? zoom : 1
    }
}

/// A capsule of light, drawn once and stretched between its round ends.
final class GlassEdgePicture {
    static let height: CGFloat = 64
    static let margin: CGFloat = 14
    static let light = GlassEdgePicture(glow: 0.95)
    static let dark = GlassEdgePicture(glow: 0.35)

    private let image: CGImage
    private static let scale: CGFloat = 2

    private init?(glow: CGFloat) {
        let margin = Self.margin, scale = Self.scale
        let size = CGSize(width: Self.height + margin * 2 + 2, height: Self.height + margin * 2)
        guard let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let shape = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin)
        func path(_ dx: CGFloat = 0) -> CGPath {
            CGPath(roundedRect: shape.offsetBy(dx: dx, dy: 0), cornerWidth: Self.height / 2, cornerHeight: Self.height / 2, transform: nil)
        }
        // Only the shadow of a line drawn outside the picture: a blurred line.
        func blurredLine(width: CGFloat, blur: CGFloat, color: CGColor) {
            context.saveGState()
            context.setShadow(offset: CGSize(width: size.width * 2 * scale, height: 0), blur: blur * 2 * scale, color: color)
            context.addPath(path(-size.width * 2))
            context.setStrokeColor(.black)
            context.setLineWidth(width)
            context.strokePath()
            context.restoreGState()
        }
        blurredLine(width: 5, blur: 5, color: CGColor(gray: 0, alpha: 0.16))
        context.addPath(path())
        context.clip()
        blurredLine(width: 16, blur: 7, color: CGColor(gray: 1, alpha: glow))
        context.addPath(path())
        context.setStrokeColor(CGColor(gray: 1, alpha: glow * 0.7))
        context.setLineWidth(1.5)
        context.strokePath()
        guard let image = context.makeImage() else { return nil }
        self.image = image
    }

    func apply(to layer: CALayer) {
        layer.contents = image
        layer.contentsScale = Self.scale
        let middle = 2 / (CGFloat(image.width) / Self.scale)
        layer.contentsCenter = CGRect(x: 0.5 - middle / 2, y: 0, width: middle, height: 1)
    }
}
