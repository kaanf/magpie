//
//  ContentView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData

extension Color {
    static func dynamic(light: Color, dark: Color) -> Color {
        Color(NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(dark)
            } else {
                return NSColor(light)
            }
        })
    }
}

enum MagpieTheme {
    static let paper = Color.dynamic(
        light: Color(red: 0.97, green: 0.97, blue: 0.96),
        dark: Color(red: 0.08, green: 0.09, blue: 0.11)
    )
    static let paperDeep = Color.dynamic(
        light: Color(red: 0.93, green: 0.94, blue: 0.92),
        dark: Color(red: 0.05, green: 0.06, blue: 0.07)
    )
    static let ink = Color.dynamic(
        light: Color(red: 0.06, green: 0.07, blue: 0.07),
        dark: Color(red: 0.95, green: 0.95, blue: 0.95)
    )
    static let mutedInk = Color.dynamic(
        light: Color(red: 0.35, green: 0.36, blue: 0.34),
        dark: Color(red: 0.65, green: 0.66, blue: 0.64)
    )
    static let hairline = Color.dynamic(
        light: Color.black.opacity(0.07),
        dark: Color.white.opacity(0.08)
    )
    static let softPanel = Color.dynamic(
        light: Color.white.opacity(0.58),
        dark: Color.black.opacity(0.40)
    )
    /// Magpie blue (#3B82F6): selection, highlighted menu rows, focus rings.
    static let accent = Color(red: 59/255, green: 130/255, blue: 246/255)

    /// Body of the Aqua "Blueberry" gel used on every primary button (+ Add,
    /// Generate variation, Visit site, Set as default, Export PNG): saturated
    /// blue, darker at the top. Text on it uses `accentGlassInk` + `.aquaInk()`.
    static let accentGlass = LinearGradient(
        stops: [
            .init(color: Color(red: 11/255, green: 79/255, blue: 194/255), location: 0),
            .init(color: Color(red: 20/255, green: 98/255, blue: 214/255), location: 0.42),
            .init(color: Color(red: 42/255, green: 132/255, blue: 236/255), location: 0.72),
            .init(color: Color(red: 79/255, green: 169/255, blue: 255/255), location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
    )
    /// White glyphs/labels on the Aqua gel.
    static let accentGlassInk = Color.white
    /// Deep navy used for the gel's rim and the embossed shadow under its text.
    static let aquaNavy = Color(red: 3/255, green: 28/255, blue: 88/255)


    // MARK: - Motion
    //
    // One small, well-damped vocabulary so every animation in the app feels the
    // same. High damping (≥0.86) removes the overshoot/bounce that made motion
    // look jittery; only `microMotion` keeps a hint of life for tactile feedback.
    // Pick the curve by intent — never inline an ad-hoc spring:
    //   • microMotion   — hover lift, button press, small scale (tactile)
    //   • uiMotion      — tabs, filters, selection, toggles, layout, zoom
    //   • overlayMotion — viewer / board / settings / large overlays
    //   • menuMotion    — floating menus & popovers (open + close)
    //   • pulse         — gentle continuous loop (drag-drop target ring)
    //   • fade          — image / screenshot crossfades
    // With Reduce Motion (Settings → Appearance, or macOS) they all snap.
    static var microMotion: Animation { motion(response: 0.30, damping: 0.86) }
    static var uiMotion: Animation { motion(response: 0.34, damping: 0.90) }
    static var overlayMotion: Animation { motion(response: 0.42, damping: 0.90) }
    static var menuMotion: Animation { motion(response: 0.26, damping: 0.92) }
    static var pulse: Animation {
        // Never repeat a snapped animation: it would strobe.
        MotionPreference.isReduced ? fade : .easeInOut(duration: 0.95).repeatForever(autoreverses: true)
    }
    private static func motion(response: Double, damping: Double) -> Animation {
        MotionPreference.isReduced ? .linear(duration: 0.01) : .spring(response: response, dampingFraction: damping)
    }
    static let fade = Animation.easeOut(duration: 0.18)

    // Viewer / inspector surfaces. Dark: neutral charcoal (no teal/blue tint);
    // light: paper. See Theme.swift for the rest of the adaptive palette.
    static let viewerBackground = Color.dynamic(
        light: Color(red: 0.95, green: 0.95, blue: 0.94),
        dark: Color(red: 0.075, green: 0.08, blue: 0.09)
    )
    static let viewerPanel = Color.dynamic(
        light: Color(red: 0.985, green: 0.985, blue: 0.98),
        dark: Color(red: 0.11, green: 0.115, blue: 0.125)
    )
    static let viewerField = Color.dynamic(
        light: Color.black.opacity(0.045),
        dark: Color(red: 0.16, green: 0.165, blue: 0.175).opacity(0.72)
    )
    static let viewerBorder = Color.dynamic(
        light: Color.black.opacity(0.08),
        dark: Color.white.opacity(0.10)
    )

    static func glassStroke(_ tint: Color = .black, opacity: Double = 0.08) -> Color {
        tint.opacity(opacity)
    }
}

struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 10
    var material: Material = .thinMaterial
    var tint: Color = .white.opacity(0.10)
    var stroke: Color = MagpieTheme.hairline

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(material)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(stroke, lineWidth: 1)
                    )
            )
    }
}

extension View {
    func magpieGlass(
        cornerRadius: CGFloat = 10,
        material: Material = .thinMaterial,
        tint: Color = .white.opacity(0.10),
        stroke: Color = MagpieTheme.hairline
    ) -> some View {
        modifier(
            GlassSurface(
                cornerRadius: cornerRadius,
                material: material,
                tint: tint,
                stroke: stroke
            )
        )
    }
}

/// The frosted pill behind every toolbar group (library switcher, search,
/// tabs, app actions, filters). Light: milky white; dark: smoked glass.
struct ToolbarPill: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 999

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dark = scheme == .dark
        content
            .background(
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(dark
                        ? Color(red: 36/255, green: 36/255, blue: 40/255).opacity(0.66)
                        : Color.white.opacity(0.82)))
                    .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.13) : Color.black.opacity(0.09), lineWidth: 0.5))
                    .elevation(.low) // bordered pill: a hint is enough
            )
    }
}

/// Classic Mac OS X Aqua gel, modelled as a translucent lens lit from above:
/// soft blue rim · saturated blue body · white gloss on the top half · cyan
/// "caustic" glow pooling at the bottom · soft blue halo around it.
/// Used by `AccentGlassCircle` and `AccentGlassCapsule` so every primary
/// button in the app shares one look.
struct AquaGel<S: InsettableShape>: View {
    let shape: S

    static func isRound(_ size: CGSize) -> Bool { abs(size.width - size.height) < 1 }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .top) {
                // Body
                shape.fill(MagpieTheme.accentGlass)
                // Caustic: light focused through the lens, collecting at the bottom.
                shape.fill(
                    EllipticalGradient(
                        colors: [
                            Color(red: 150/255, green: 225/255, blue: 1).opacity(0.95),
                            Color(red: 110/255, green: 200/255, blue: 1).opacity(0.35),
                            .clear,
                        ],
                        center: .bottom,
                        startRadiusFraction: 0,
                        endRadiusFraction: 0.75
                    )
                )
                // Inner shade under the top rim, and a thin light line at the bottom.
                shape.strokeBorder(
                    LinearGradient(
                        colors: [MagpieTheme.aquaNavy.opacity(0.3), .clear, Color(red: 190/255, green: 240/255, blue: 1).opacity(0.6)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
                .blur(radius: 0.8)
                .clipShape(shape)
                // Gloss: white reflection on the top half with a crisp lower edge.
                Capsule()
                    .fill(LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.97), location: 0),
                            .init(color: .white.opacity(0.62), location: 0.45),
                            .init(color: .white.opacity(0.14), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(height: h * (Self.isRound(geo.size) ? 0.42 : 0.47))
                    // On a circle a near-full-width gloss runs into the rim and
                    // the top reads as sliced off; inset it like classic Aqua.
                    .padding(.horizontal, Self.isRound(geo.size) ? geo.size.width * 0.2 : max(4, h * 0.14))
                    .padding(.top, Self.isRound(geo.size) ? 1.5 : 2)
                // Rim: a soft edge in the body's own blue, not a dark outline.
                shape.strokeBorder(Color(red: 20/255, green: 75/255, blue: 180/255).opacity(0.35), lineWidth: 0.5)
            }
            // Keep the gloss inside the shape: on a circle the capsule
            // highlight pokes out past the rim and the top looks cut off.
            .clipShape(shape)
        }
        .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1.5)
        .shadow(color: Color(red: 40/255, green: 130/255, blue: 1).opacity(0.45), radius: 7, y: 3)
        .flattened(margin: 14)
    }
}

/// The secondary Aqua push button: the same lens as `AquaGel`, but clear
/// instead of blue — the white/grey "non-default" button from classic
/// Mac OS X dialogs (Cancel next to the blue OK). Grey rim · pale body that
/// dips to grey in the middle · white gloss on the top half · soft white
/// glow pooling at the bottom. In dark mode the same lens in graphite.
/// Every secondary action uses it so it reads as a quieter sibling of the gel.
struct AquaSecondary<S: InsettableShape>: View {
    let shape: S

    static func isRound(_ size: CGSize) -> Bool { abs(size.width - size.height) < 1 }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .top) {
                // Body: light top, greyest just below the middle, lifting again at the bottom.
                shape.fill(LinearGradient(
                    stops: dark
                        ? [.init(color: Color(white: 0.34), location: 0),
                           .init(color: Color(white: 0.22), location: 0.55),
                           .init(color: Color(white: 0.27), location: 1)]
                        : [.init(color: Color(white: 0.97), location: 0),
                           .init(color: Color(white: 0.85), location: 0.55),
                           .init(color: Color(white: 0.95), location: 1)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                // Caustic: light collecting at the bottom of the lens.
                shape.fill(
                    EllipticalGradient(
                        colors: [Color.white.opacity(dark ? 0.16 : 0.95), Color.white.opacity(dark ? 0.04 : 0.3), .clear],
                        center: .bottom,
                        startRadiusFraction: 0,
                        endRadiusFraction: 0.75
                    )
                )
                // Inner shade under the top rim.
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.black.opacity(dark ? 0.35 : 0.14), .clear, Color.white.opacity(dark ? 0.12 : 0.7)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
                .blur(radius: 0.8)
                .clipShape(shape)
                // Gloss: white reflection on the top half with a crisp lower edge.
                Capsule()
                    .fill(LinearGradient(
                        stops: [
                            .init(color: .white.opacity(dark ? 0.30 : 1.0), location: 0),
                            .init(color: .white.opacity(dark ? 0.12 : 0.7), location: 0.45),
                            .init(color: .white.opacity(dark ? 0.02 : 0.2), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(height: h * (Self.isRound(geo.size) ? 0.42 : 0.47))
                    // On a circle a near-full-width gloss runs into the rim and
                    // the top reads as sliced off; inset it like classic Aqua.
                    .padding(.horizontal, Self.isRound(geo.size) ? geo.size.width * 0.2 : max(4, h * 0.14))
                    .padding(.top, Self.isRound(geo.size) ? 1.5 : 2)
                // Rim: a soft grey edge.
                shape.strokeBorder(Color.black.opacity(dark ? 0.55 : 0.26), lineWidth: 0.5)
            }
            // Keep the gloss inside the shape (see `AquaGel`).
            .clipShape(shape)
        }
        .shadow(color: .black.opacity(dark ? 0.35 : 0.14), radius: 1.2, y: 1)
        .flattened(margin: 4)
    }
}

extension View {
    /// Renders the view, shadows included, into one bitmap (`drawingGroup`).
    /// The Aqua lenses stack gradients, a blur and shadows; drawn live, the
    /// window server redid all of it on every frame something around them
    /// moved (the inspector slide: ~19 ms per frame, measured). Flattened,
    /// it is drawn once and only composited. `margin` keeps the shadows from
    /// being clipped. Only for pure drawing — never around text fields or
    /// other AppKit-backed views.
    func flattened(margin: CGFloat) -> some View {
        padding(margin).drawingGroup().padding(-margin)
    }
}

/// Secondary Aqua capsule (see `AquaSecondary`).
struct AquaSecondaryCapsule: View {
    var body: some View {
        AquaSecondary(shape: Capsule())
    }
}

extension View {
    /// Text/glyph on the secondary Aqua button: dark grey with a white
    /// emboss below in light mode, near-white with a dark drop in dark mode.
    func aquaSecondaryInk() -> some View {
        modifier(AquaSecondaryInk())
    }
}

private struct AquaSecondaryInk: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content
            .foregroundStyle(dark ? Color(white: 0.92) : Color(white: 0.16))
            .shadow(color: dark ? .black.opacity(0.6) : .white.opacity(0.85), radius: 0, y: dark ? -0.5 : 0.5)
    }
}

extension View {
    /// Embossed white text/glyph on the Aqua gel (navy shade above, soft drop below).
    func aquaInk() -> some View {
        self
            .shadow(color: MagpieTheme.aquaNavy.opacity(0.55), radius: 0, y: -0.5)
            .shadow(color: MagpieTheme.aquaNavy.opacity(0.5), radius: 1, y: 1)
    }
}

/// Round Aqua gel button face.
struct AccentGlassCircle: View {
    var body: some View {
        AquaGel(shape: Circle())
    }
}

extension View {
    func toolbarPill(cornerRadius: CGFloat = 999) -> some View {
        modifier(ToolbarPill(cornerRadius: cornerRadius))
    }
}

/// Subtle "lift" on hover — a small scale-up plus the next elevation step.
/// Used to give every card in the app the same tactile response.
struct HoverLift: ViewModifier {
    var scale: CGFloat = 1.02
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered ? scale : 1.0)
            .elevation(isHovered ? .mid : .low)
            .animation(MagpieTheme.microMotion, value: isHovered)
            .onHover { isHovered = $0 }
    }
}

extension View {
    func hoverLift(scale: CGFloat = 1.02) -> some View {
        modifier(HoverLift(scale: scale))
    }
}

struct LibraryAmbientBackground: View {
    let featuredAsset: AssetItem?
    /// Pre-blurred 64 px copy (see `ViewerBackdrop`). Was a live 76 pt blur
    /// over a window-sized image: the render server recomputed it on every
    /// frame anything moved above it (grid scroll, viewer fade-out).
    @State private var backgroundImage: CGImage?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    MagpieTheme.paper,
                    colorScheme == .dark ? Color(red: 0.06, green: 0.07, blue: 0.09) : Color(red: 0.96, green: 0.96, blue: 0.95),
                    MagpieTheme.paperDeep
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let backgroundImage {
                ViewerBackdropLayer(
                    image: backgroundImage,
                    opacity: colorScheme == .dark ? 0.18 : 0.24,
                    overscan: 0.12
                )
                .allowsHitTesting(false)
            }

            LinearGradient(
                colors: [
                    colorScheme == .dark ? Color.black.opacity(0.4) : Color.white.opacity(0.82),
                    colorScheme == .dark ? Color.black.opacity(0.2) : Color.white.opacity(0.50),
                    MagpieTheme.paper.opacity(0.88)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
        .onAppear(perform: loadBackgroundImage)
        .onChange(of: featuredAsset?.id) { _, _ in
            loadBackgroundImage()
        }
    }

    private func loadBackgroundImage() {
        guard let featuredAsset,
              !featuredAsset.relativeFilePath.isEmpty,
              featuredAsset.assetType != .codeSnippet,
              featuredAsset.assetType != .webLink else {
            backgroundImage = nil
            return
        }

        Task {
            let image = await ViewerBackdrop.image(for: featuredAsset.relativeFilePath, style: .library)
            await MainActor.run {
                if featuredAsset.id == self.featuredAsset?.id {
                    backgroundImage = image
                }
            }
        }
    }
}

/// Rescues the window onto whatever display the user is actually looking at.
/// On a multi-monitor setup SwiftUI tends to (re)open the window on the last
/// "active" screen — which may be a monitor the user isn't watching, making the
/// app seem to "not show up". On launch we bring the window to front and, if it
/// isn't on the screen under the cursor, recenter it there. If it's already on
/// the cursor's screen we leave the user's manual placement alone.
/// Window state the toolbar layout depends on.
@Observable
final class WindowChrome {
    static let shared = WindowChrome()

    /// In full screen there are no traffic lights, so the row needs no inset for them.
    fileprivate(set) var isFullScreen = false

    // Golden Gate toolbar band: one 56 pt bar holding the traffic lights and
    // the toolbar row side by side (design: Cape → "Golden Gate × Aqua" → 02).
    static let bandHeight: CGFloat = 56
    static let rowHeight: CGFloat = 38
    /// Traffic lights' leading margin.
    static let lightsLeading: CGFloat = 20

    /// Top of every screen's 38 pt toolbar row (centred in the band).
    var toolbarRowTop: CGFloat { (Self.bandHeight - Self.rowHeight) / 2 }
    /// Height of the toolbar the window content starts under (Aqua sheets
    /// drop from its lower edge).
    var toolbarHeight: CGFloat { NativeToolbarExperiment.isOn ? 52 : Self.bandHeight }

    /// Gap between the last traffic light and the first toolbar control.
    static let lightsGap: CGFloat = 12
    /// Right edge of the zoom (green) button, measured when the lights are
    /// placed — its size and spacing differ between macOS versions.
    fileprivate(set) var lightsTrailing: CGFloat = 74
    /// Extra leading room the row leaves for the traffic lights (after its
    /// usual side padding), so the first control sits `lightsGap` after them.
    /// Zero in full screen, where there are none.
    var lightsInset: CGFloat {
        guard !isFullScreen, !NativeToolbarExperiment.isOn else { return 0 }
        return max(0, lightsTrailing + Self.lightsGap - ToolbarMetrics.sidePadding)
    }

    private var observers: [NSObjectProtocol] = []
    private var appearanceObservation: NSKeyValueObservation?

    func observe(_ window: NSWindow) {
        // In full screen macOS moves the toolbar to a window of its own and
        // paints it with this color: keep it equal to `ToolbarBand`.
        window.backgroundColor = NSColor(MagpieTheme.viewerBackground)
        // A window restored straight into full screen posts no notification.
        isFullScreen = window.styleMask.contains(.fullScreen)
        layoutTrafficLights(window)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let relayout: (Notification) -> Void = { [weak self, weak window] _ in
            guard let window else { return }
            self?.layoutTrafficLights(window)
        }
        observers = [
            center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                self?.isFullScreen = true
            },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                self?.isFullScreen = false
                if let window { self?.layoutTrafficLights(window) }
            },
            // AppKit puts the buttons back on resize/activation: re-apply.
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main, using: relayout),
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main, using: relayout),
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main, using: relayout),
            center.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main, using: relayout),
        ]
        // A theme switch re-lays out the title bar and puts the buttons back
        // in the top-left corner: re-apply once AppKit is done.
        appearanceObservation = window.observe(\.effectiveAppearance) { [weak self] window, _ in
            DispatchQueue.main.async { self?.layoutTrafficLights(window) }
        }
        // Any other title-bar relayout AppKit does on its own (it resets the
        // container's frame) is caught here.
        if let container = window.standardWindowButton(.closeButton)?.superview?.superview {
            container.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: container, queue: .main) { [weak self, weak window] _ in
                guard let window else { return }
                DispatchQueue.main.async { self?.layoutTrafficLights(window) }
            })
        }
    }

    /// Centres the traffic lights vertically in the toolbar band (the same
    /// technique Electron uses for `trafficLightPosition`): grow the titlebar
    /// container to the band's height and place the three buttons inside it.
    func layoutTrafficLights(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              !NativeToolbarExperiment.isOn,
              let close = window.standardWindowButton(.closeButton),
              let mini = window.standardWindowButton(.miniaturizeButton),
              let zoom = window.standardWindowButton(.zoomButton),
              let container = close.superview?.superview else { return }
        let height = Self.bandHeight
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        // Only write real changes: the frame-change observer calls back here.
        if container.frame != frame { container.frame = frame }
        let spacing = mini.frame.origin.x - close.frame.origin.x
        for (i, button) in [close, mini, zoom].enumerated() {
            var origin = button.frame.origin
            origin.x = Self.lightsLeading + CGFloat(i) * (spacing > 0 ? spacing : 20)
            origin.y = (height - button.frame.height) / 2
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
        let trailing = zoom.frame.maxX
        if lightsTrailing != trailing { lightsTrailing = trailing }
    }
}

private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            WindowChrome.shared.observe(window)
            let mouse = NSEvent.mouseLocation
            let cursorScreen = NSScreen.screens.first { $0.frame.contains(mouse) }
            // First launch: SwiftUI doesn't reliably honour `.defaultSize` and can
            // open the window across the whole screen. Apply the default size
            // ourselves once, centred; after that the saved frame is respected.
            let defaults = UserDefaults.standard
            if !defaults.bool(forKey: "didApplyInitialWindowSize"),
               !window.styleMask.contains(.fullScreen),
               let screen = cursorScreen ?? window.screen ?? NSScreen.main {
                let vf = screen.visibleFrame
                let size = NSSize(width: min(MagpieApp.defaultWindowSize.width, vf.width),
                                  height: min(MagpieApp.defaultWindowSize.height, vf.height))
                let frame = NSRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2,
                                   width: size.width, height: size.height)
                window.setFrame(frame, display: true)
                defaults.set(true, forKey: "didApplyInitialWindowSize")
            } else if let screen = cursorScreen, !window.frame.intersects(screen.frame) {
                let vf = screen.visibleFrame
                var frame = window.frame
                frame.origin.x = vf.midX - frame.width / 2
                frame.origin.y = vf.midY - frame.height / 2
                window.setFrame(frame, display: true)
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            #if DEBUG
            // Screenshot hooks: `-debugFullScreen YES`, `-debugWindowWidth 900`
            let debugWidth = defaults.double(forKey: "debugWindowWidth")
            if debugWidth > 0 {
                var frame = window.frame
                frame.size.width = debugWidth
                window.setFrame(frame, display: true)
            }
            if defaults.bool(forKey: "debugFullScreen") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { window.toggleFullScreen(nil) }
            }
            #endif
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \AssetItem.dateAdded, order: .reverse) private var allAssets: [AssetItem]

    // Global UI zoom (⌘+ / ⌘- / ⌘0), like Notes or Messages.
    @AppStorage("uiZoom") private var uiZoom: Double = 1.0
    // The library the user is currently looking at. Everything below is filtered
    // to it; switching libraries (from the "Library ▾" menu) re-filters here.
    @AppStorage("activeLibraryID") private var activeLibraryIDString: String = ""

    // Global screenshot hotkey (configurable in Settings). Defaults to ⌘⇧7
    // (keyCode 26 = "7", modifiers cmd|shift = 768). System-wide capture.
    @AppStorage("screenshotHotKeyEnabled") private var screenshotHotKeyEnabled = true
    @AppStorage("screenshotHotKeyCode") private var screenshotHotKeyCode = 26
    @AppStorage("screenshotHotKeyModifiers") private var screenshotHotKeyModifiers = 768

    @Namespace private var galleryNamespace

    // Lives here (not in GalleryGridView) only because the viewer open/close
    // animation below is keyed on it. Category, search, column count and the
    // import dialog are gallery-only state and live in GalleryGridView, so
    // changing them doesn't re-render (and re-filter) from the root.
    @State private var selectedAsset: AssetItem?

    /// Assets that belong to the active library. Before the first library is
    /// seeded (activeID == nil) nothing is hidden, so the app never looks empty.
    private var libraryAssets: [AssetItem] {
        let activeID = UUID(uuidString: activeLibraryIDString)
        return allAssets.filter { !$0.isDeleted && $0.isShownInApp && (activeID == nil || $0.libraryID == activeID) }
    }

    var body: some View {
        // Filter once per render, outside the GeometryReader: its closure re-runs
        // on every frame of a window resize or zoom animation, and computing the
        // list in there re-filtered the whole library (twice) each frame. Built
        // here, the closure reuses the same array and the gallery sees unchanged
        // input.
        let assets = libraryAssets
        let featuredAsset = assets.first { !$0.isTrash }
        return GeometryReader { geo in
            ZStack {
                LibraryAmbientBackground(featuredAsset: featuredAsset)

                GalleryGridView(
                    assets: assets,
                    selectedAsset: $selectedAsset,
                    animationNamespace: galleryNamespace
                )
            }
            // Zoom recipe: lay out at the inverse size, scale up to fill, then pin
            // to the real size. This makes the whole UI reflow (not just blur).
            .frame(width: geo.size.width / uiZoom, height: geo.size.height / uiZoom)
            .scaleEffect(uiZoom, anchor: .topLeading)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .animation(MagpieTheme.uiMotion, value: uiZoom)
        }
        .background(WindowConfigurator())
        .ignoresSafeArea()
        .focusEffectDisabled()
        // The viewer's open/close animation lives on its own container in
        // GalleryGridView (scoped there so it doesn't animate the library).
        // The theme's single source of truth (ThemeStore, see Theme.swift) —
        // it also follows macOS when the user picked "System".
        .magpieColorScheme()
        .onAppear {
            #if SCROLLBENCH
            // The scripted pinch (`-debugPinch YES`) is measured by screen
            // recording instead; the scroll bench would fight it.
            if !UserDefaults.standard.bool(forKey: "debugPinch") { ScrollBench.start() }
            #endif
            LibraryManager.ensureActive(context: modelContext)
            DispatchQueue.main.async { MagpieApp.presentStoreIssue() }
            #if DEBUG || SCROLLBENCH
            DebugSeed.seedIfRequested(context: modelContext)
            // A test store must never receive Safari saves or MCP writes meant
            // for the real library: don't open the local ports at all.
            if DebugSeed.storeDirectory != nil { return }
            #endif
            TrashCleaner.runAtLaunch(context: modelContext)
            HTMLTitle.repairStoredTitles(in: modelContext)
            configureScreenshotHotKey()
            // Bring up the local MCP server if the user has enabled it (Settings → MCP Server).
            MCPServerManager.shared.configure(container: modelContext.container)
            MCPServerManager.shared.startIfEnabled()
            // Local bridge for the Safari extension (right-click → Save to Magpie).
            BrowserExtensionBridge.shared.configure(container: modelContext.container)
            BrowserExtensionBridge.shared.startIfEnabled()
            Task { await UpdateChecker.shared.checkAtLaunch() }
        }
        .onChange(of: screenshotHotKeyEnabled) { _, _ in configureScreenshotHotKey() }
        .onChange(of: screenshotHotKeyCode) { _, _ in configureScreenshotHotKey() }
        .onChange(of: screenshotHotKeyModifiers) { _, _ in configureScreenshotHotKey() }
    }

    private func configureScreenshotHotKey() {
        GlobalHotKeyManager.shared.onTrigger = {
            ScreenshotCapture.captureInteractive(into: modelContext)
        }
        GlobalHotKeyManager.shared.update(
            keyCode: screenshotHotKeyCode,
            carbonModifiers: screenshotHotKeyModifiers,
            enabled: screenshotHotKeyEnabled
        )
    }
}

#Preview {
    ContentView()
        .modelContainer(for: AssetItem.self, inMemory: true)
}
