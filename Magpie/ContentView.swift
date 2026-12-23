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

    /// The pale "glass" blue used on primary buttons (+, Generate variation,
    /// Set as default, Export PNG). Text on it uses `accentGlassInk`.
    static let accentGlass = LinearGradient(
        stops: [
            .init(color: Color(red: 237/255, green: 244/255, blue: 255/255), location: 0),
            .init(color: Color(red: 214/255, green: 231/255, blue: 255/255), location: 0.18),
            .init(color: Color(red: 162/255, green: 199/255, blue: 255/255), location: 0.50),
            .init(color: Color(red: 153/255, green: 203/255, blue: 248/255), location: 0.80),
            .init(color: Color(red: 162/255, green: 210/255, blue: 247/255), location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
    )
    static let accentGlassInk = Color(red: 11/255, green: 26/255, blue: 58/255)

    /// Top inset that keeps content clear of the macOS window controls
    /// (the red/yellow/green "traffic lights") on our hidden-title-bar window.
    static let titleBarInset: CGFloat = 46

    /// Vertical centre of the traffic lights (the window carries an empty
    /// unified toolbar, see WindowConfigurator). Toolbar rows that share the
    /// line with the lights are centred on this.
    static let trafficLightCenterY: CGFloat = 26
    /// Room the traffic lights take on the left of a toolbar row.
    static let trafficLightInset: CGFloat = 92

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
    static let microMotion = Animation.spring(response: 0.30, dampingFraction: 0.86)
    static let uiMotion = Animation.spring(response: 0.34, dampingFraction: 0.90)
    static let overlayMotion = Animation.spring(response: 0.42, dampingFraction: 0.90)
    static let menuMotion = Animation.spring(response: 0.26, dampingFraction: 0.92)
    static let pulse = Animation.easeInOut(duration: 0.95).repeatForever(autoreverses: true)
    static let fade = Animation.easeOut(duration: 0.18)

    // Neutral charcoal — matches GatherOS inspector (no teal/blue tint)
    static let viewerBackground = Color(red: 0.075, green: 0.08, blue: 0.09)
    static let viewerPanel = Color(red: 0.11, green: 0.115, blue: 0.125)
    static let viewerField = Color(red: 0.16, green: 0.165, blue: 0.175).opacity(0.72)
    static let viewerBorder = Color.white.opacity(0.10)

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
                    .shadow(color: .black.opacity(dark ? 0.0 : 0.04), radius: 1, y: 1)
                    .shadow(color: .black.opacity(dark ? 0.35 : 0.05), radius: dark ? 14 : 9, y: dark ? 8 : 6)
            )
    }
}

/// Round pale-blue glass button face (the toolbar "+").
struct AccentGlassCircle: View {
    var body: some View {
        Circle()
            .fill(MagpieTheme.accentGlass)
            .overlay(
                // Soft inner glow at the bottom, like the design's inset highlight.
                Circle()
                    .fill(LinearGradient(colors: [.clear, .white.opacity(0.45)], startPoint: .center, endPoint: .bottom))
            )
            .shadow(color: Color(red: 20/255, green: 50/255, blue: 110/255).opacity(0.25), radius: 1, y: 1)
            .shadow(color: Color(red: 20/255, green: 50/255, blue: 110/255).opacity(0.16), radius: 4, y: 3)
    }
}

extension View {
    func toolbarPill(cornerRadius: CGFloat = 999) -> some View {
        modifier(ToolbarPill(cornerRadius: cornerRadius))
    }
}

/// Subtle "lift" on hover — a small scale-up plus a deeper shadow.
/// Used to give every card in the app the same tactile response.
struct HoverLift: ViewModifier {
    var scale: CGFloat = 1.02
    var liftedRadius: CGFloat = 12
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered ? scale : 1.0)
            .shadow(
                color: Color.black.opacity(isHovered ? 0.15 : 0.05),
                radius: isHovered ? liftedRadius : 5,
                y: isHovered ? 6 : 2
            )
            .animation(MagpieTheme.microMotion, value: isHovered)
            .onHover { isHovered = $0 }
    }
}

extension View {
    func hoverLift(scale: CGFloat = 1.02, liftedRadius: CGFloat = 12) -> some View {
        modifier(HoverLift(scale: scale, liftedRadius: liftedRadius))
    }
}

struct LibraryAmbientBackground: View {
    let featuredAsset: AssetItem?
    @State private var backgroundImage: NSImage?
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
                GeometryReader { geo in
                    Image(nsImage: backgroundImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 76, opaque: true)
                        .saturation(1.12)
                        .opacity(colorScheme == .dark ? 0.18 : 0.24)
                        .scaleEffect(1.24)
                        .allowsHitTesting(false)
                        .clipped()
                        .drawingGroup() // Rasterize to GPU — prevents re-computing blur every frame
                }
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
            let image = await ImageCache.shared.thumbnail(
                for: featuredAsset.relativeFilePath,
                maxSize: 300 // Small is fine — it's heavily blurred and aligns with quantized size
            )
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

    /// In full screen there are no traffic lights, and the spacer toolbar is
    /// removed (AppKit would draw it as an opaque bar over our toolbar row).
    fileprivate(set) var isFullScreen = false

    /// Left room the toolbar row keeps free for the traffic lights.
    var leadingInset: CGFloat { isFullScreen ? 20 : MagpieTheme.trafficLightInset }

    private var observers: [NSObjectProtocol] = []

    /// An empty unified toolbar makes the (transparent) title bar taller, which
    /// drops the traffic lights onto the same line as our toolbar row.
    static func attachSpacerToolbar(to window: NSWindow) {
        // A window restored straight into full screen never posts
        // willEnterFullScreen, so check the style mask too.
        let fullScreen = window.styleMask.contains(.fullScreen)
        shared.isFullScreen = fullScreen
        if fullScreen {
            window.toolbar = nil
            return
        }
        if window.toolbar == nil {
            let toolbar = NSToolbar(identifier: "MagpieMainToolbar")
            toolbar.showsBaselineSeparator = false
            window.toolbar = toolbar
        }
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
    }

    func observe(_ window: NSWindow) {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                window.toolbar = nil
                self?.isFullScreen = true
            },
            center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                window.toolbar = nil
                self?.isFullScreen = true
            },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                WindowChrome.attachSpacerToolbar(to: window)
                self?.isFullScreen = false
            },
        ]
    }
}

private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            // An empty unified toolbar makes the (transparent) title bar taller,
            // which drops the traffic lights onto the same line as our toolbar
            // row instead of leaving them pinned to the very top edge.
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            WindowChrome.attachSpacerToolbar(to: window)
            WindowChrome.shared.observe(window)
            let mouse = NSEvent.mouseLocation
            let cursorScreen = NSScreen.screens.first { $0.frame.contains(mouse) }
            if let screen = cursorScreen, !window.frame.intersects(screen.frame) {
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
            let defaults = UserDefaults.standard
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

    @AppStorage("isDarkMode") private var isDarkMode = false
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

    @State private var selectedCategory: SidebarCategory = .all
    @State private var selectedAsset: AssetItem?
    @State private var searchText: String = ""
    @State private var columnCount: Double = 4
    @State private var isImporting: Bool = false

    /// Assets that belong to the active library. Before the first library is
    /// seeded (activeID == nil) nothing is hidden, so the app never looks empty.
    private var libraryAssets: [AssetItem] {
        let activeID = UUID(uuidString: activeLibraryIDString)
        return allAssets.filter { !$0.isDeleted && (activeID == nil || $0.libraryID == activeID) }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LibraryAmbientBackground(featuredAsset: libraryAssets.first { !$0.isTrash })

                GalleryGridView(
                    assets: libraryAssets,
                    selectedCategory: $selectedCategory,
                    selectedAsset: $selectedAsset,
                    searchText: $searchText,
                    columnCount: $columnCount,
                    isImporting: $isImporting,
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
        // Single source of truth for the viewer open/close animation —
        // every place that sets selectedAsset gets the same smooth motion.
        .animation(MagpieTheme.overlayMotion, value: selectedAsset != nil)
        .preferredColorScheme(isDarkMode ? .dark : .light)
        .onChange(of: selectedCategory) { _, _ in
            selectedAsset = nil
        }
        .onAppear {
            LibraryManager.ensureActive(context: modelContext)
            configureScreenshotHotKey()
            // Bring up the local MCP server if the user has enabled it (Settings → MCP Server).
            MCPServerManager.shared.configure(container: modelContext.container)
            MCPServerManager.shared.startIfEnabled()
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
