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
    static let ink = Color.dynamic(
        light: Color(red: 0.06, green: 0.07, blue: 0.07),
        dark: Color(red: 0.95, green: 0.95, blue: 0.95)
    )
    /// Magpie blue (#3B82F6): selection, highlighted menu rows, focus rings.
    static let accent = Color(red: 59/255, green: 130/255, blue: 246/255)



    // MARK: - Motion
    //
    // One small, well-damped vocabulary so every animation in the app feels the
    // same. High damping (≥0.86) removes the overshoot/bounce that made motion
    // look jittery; only `microMotion` keeps a hint of life for tactile feedback.
    // Pick the curve by intent — never inline an ad-hoc spring:
    //   • microMotion   — hover lift, button press, small scale (tactile)
    //   • uiMotion      — tabs, filters, selection, toggles, layout, zoom
    //   • overlayMotion — viewer / settings / large overlays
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
    /// The bottom menu changing its content and width.
    static var stretchMotion: Animation { motion(response: 0.22, damping: 0.92) }
    /// The same, pulled apart like a liquid (MenuStretch).
    static var liquidMotion: Animation { motion(response: liquidSpring.response, damping: liquidSpring.damping) }
    static let liquidSpring = (response: 0.36, damping: 0.78)
    static let fade = Animation.easeOut(duration: 0.18)

    // Viewer / inspector surfaces. Dark: neutral charcoal (no teal/blue tint);
    // light: paper. See Theme.swift for the rest of the adaptive palette.
    /// The page behind everything.
    static let page = Color.dynamic(
        light: Color(white: 246/255),
        dark: Color(red: 20/255, green: 20/255, blue: 21/255)
    )
}

/// Rescues the window onto whatever display the user is actually looking at.
/// On a multi-monitor setup SwiftUI tends to (re)open the window on the last
/// "active" screen — which may be a monitor the user isn't watching, making the
/// app seem to "not show up". On launch we bring the window to front and, if it
/// isn't on the screen under the cursor, recenter it there. If it's already on
/// the cursor's screen we leave the user's manual placement alone.
/// Window state the top edge depends on.
@Observable
final class WindowChrome {
    static let shared = WindowChrome()

    /// In full screen there are no traffic lights, so no pill behind them.
    fileprivate(set) var isFullScreen = false

    /// Height of the empty window toolbar (see `emptyWindowToolbar`).
    static let titleBarHeight: CGFloat = 52

    /// The three window buttons, measured from the window's top-left corner
    /// (`WindowButtonsPill` goes behind them).
    private(set) var buttonsFrame: CGRect = .zero

    private func measureButtons(_ window: NSWindow) {
        guard let content = window.contentView?.superview,
              let close = window.standardWindowButton(.closeButton),
              let zoom = window.standardWindowButton(.zoomButton) else { return }
        // In full screen they are gone, or in a window of their own.
        guard !window.styleMask.contains(.fullScreen) else { return }
        let rect = content.convert(close.bounds, from: close).union(content.convert(zoom.bounds, from: zoom))
        let y = content.isFlipped ? rect.minY : content.bounds.height - rect.maxY
        let frame = CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
        if frame != buttonsFrame { buttonsFrame = frame }
    }

    private var observers: [NSObjectProtocol] = []
    private var appearanceObservation: NSKeyValueObservation?

    func observe(_ window: NSWindow) {
        // The title bar that comes down in full screen is painted with this color.
        window.backgroundColor = NSColor(MagpieTheme.page)
        // A window restored straight into full screen posts no notification.
        isFullScreen = window.styleMask.contains(.fullScreen)
        // In full screen macOS moves the empty toolbar to a window of its own: a
        // strip over the cards. SwiftUI's `toolbarVisibility` didn't remove it.
        window.toolbar?.isVisible = !isFullScreen
        measureButtons(window)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let relayout: (Notification) -> Void = { [weak self, weak window] _ in
            guard let window else { return }
            self?.measureButtons(window)
        }
        observers = [
            center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                self?.isFullScreen = true
                window?.toolbar?.isVisible = false
            },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                self?.isFullScreen = false
                // After the animation, so it doesn't change the window's layout midway.
                window?.toolbar?.isVisible = true
                if let window { self?.measureButtons(window) }
            },
            // AppKit lays the buttons out again on resize and activation.
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main, using: relayout),
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main, using: relayout),
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main, using: relayout),
            center.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main, using: relayout),
        ]
        // A theme switch lays out the title bar again: measure once AppKit is done.
        appearanceObservation = window.observe(\.effectiveAppearance) { [weak self] window, _ in
            DispatchQueue.main.async { self?.measureButtons(window) }
        }
        // Any other title-bar relayout AppKit does on its own (it resets the
        // container's frame) is caught here.
        if let container = window.standardWindowButton(.closeButton)?.superview?.superview {
            container.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: container, queue: .main) { [weak self, weak window] _ in
                guard let window else { return }
                DispatchQueue.main.async { self?.measureButtons(window) }
            })
        }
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
            // Screenshot hooks: `-debugFullScreen YES`, `-debugWindowWidth 900 -debugWindowHeight 832`
            let debugWidth = defaults.double(forKey: "debugWindowWidth")
            if debugWidth > 0 {
                var frame = window.frame
                frame.size.width = debugWidth
                let debugHeight = defaults.double(forKey: "debugWindowHeight")
                if debugHeight > 0 { frame.size.height = debugHeight }
                window.setFrame(frame, display: true)
            }
            if defaults.bool(forKey: "debugFullScreen") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { window.toggleFullScreen(nil) }
                // `-debugLeaveFullScreen 9`: and out again after that many seconds.
                let leave = defaults.double(forKey: "debugLeaveFullScreen")
                if leave > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + leave) { window.toggleFullScreen(nil) } }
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

    // What only the gallery uses (the open asset, category, search, columns…)
    // is state of GalleryGridView: a change here re-filters the whole library.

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
        return GeometryReader { geo in
            ZStack {
                MagpieTheme.page

                GalleryGridView(assets: assets)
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
            if DebugSeed.storeDirectory != nil {
                #if DEBUG
                if BrowserExtensionBridge.debugPort != nil {
                    BrowserExtensionBridge.shared.configure(container: modelContext.container)
                    BrowserExtensionBridge.shared.start()
                }
                #endif
                return
            }
            #endif
            TrashCleaner.runAtLaunch(context: modelContext)
            HTMLTitle.repairStoredTitles(in: modelContext)
            configureScreenshotHotKey()
            // Bring up the local MCP server if the user has enabled it (Settings → Agents).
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
