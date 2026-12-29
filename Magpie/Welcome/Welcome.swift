//
//  Welcome.swift
//  Magpie
//
//  The first launch: the name is written into the sky, three short pages, and
//  the sky leaves through the top while the library follows from below. The
//  pages are in WelcomeView, the sky in WelcomeSky. Again: Help → Welcome.
//  (Design: design/onboarding, Cape → "Cumulus Onboarding" → A)
//

import SwiftUI

extension Notification.Name {
    /// Help → Welcome to Cumulus.
    static let magpieOpenWelcome = Notification.Name("magpieOpenWelcome")
}

@Observable
final class Welcome {
    static let pages = ["Welcome", "Saves", "Agent"]

    private(set) var isOpen: Bool
    /// The page; nil while the name is being written.
    private(set) var step: Int?
    /// The sky is on its way out: the menu is the library's again.
    private(set) var isLeaving = false
    /// 0: the library waits below the window; 1: it is in its place.
    private(set) var lift = 1.0
    /// The sky turns first, the panels follow (`choose`).
    private(set) var nextIsDark: Bool?
    /// The sample saves are in the library.
    var hasSamples = false

    @ObservationIgnored let detector = CLIAgentDetector()
    /// A shortcut being recorded takes Esc.
    @ObservationIgnored let overlays = SettingsOverlays()

    init() { isOpen = Self.isDue }

    // MARK: First launch

    private static let pendingKey = "welcomePending"

    /// Set on the very first launch, cleared once the welcome is over: quitting
    /// halfway brings it back. People who already use the app never get it by itself.
    private static var isDue: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: pendingKey) == nil {
            defaults.set(!defaults.bool(forKey: "didApplyInitialWindowSize"), forKey: pendingKey)
        }
        #if DEBUG || SCROLLBENCH
        // Test stores measure the library; `-welcomePending YES` still opens it.
        if DebugSeed.storeDirectory != nil, UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[pendingKey] == nil { return false }
        #endif
        return defaults.bool(forKey: pendingKey)
    }

    func open() {
        guard !isOpen else { return }
        (step, isLeaving, lift, nextIsDark) = (nil, false, 1, nil)
        withAnimation(.easeOut(duration: 0.3)) { isOpen = true }
    }

    // MARK: Moving on

    func endIntro() {
        guard isOpen, step == nil else { return }
        withAnimation(MagpieTheme.menuMotion) { step = 0 }
    }

    func go(to page: Int) {
        guard !isLeaving, Self.pages.indices.contains(page) else { return }
        // Asking the shell takes a moment: ready by the time its page opens.
        if page > 0, detector.statuses.isEmpty { detector.detectAll() }
        withAnimation(MagpieTheme.menuMotion) { step = page }
    }

    func next() {
        guard let step else { return endIntro() }
        if step == Self.pages.count - 1 { leave() } else { go(to: step + 1) }
    }

    func back() { if let step { go(to: step - 1) } }

    func skip() { step == nil ? endIntro() : leave() }

    /// Without Metal there is no sky, and nothing to stand on it.
    func skyFailed() { finish() }

    private func leave() {
        guard isOpen, !isLeaving else { return }
        UserDefaults.standard.set(false, forKey: Self.pendingKey)
        guard !MotionPreference.isReduced else {
            withAnimation(.easeOut(duration: 0.3)) { finish() }
            return
        }
        lift = 0
        withAnimation(MagpieTheme.liquidMotion) { isLeaving = true }
        // The library first lies down below the window, then it moves.
        DispatchQueue.main.async { [self] in
            withAnimation(Animation(WelcomeGlide())) { lift = 1 } completion: { self.finish() }
        }
    }

    private func finish() {
        UserDefaults.standard.set(false, forKey: Self.pendingKey)
        lift = 1
        isOpen = false
    }

    /// From one page to the next: the window and an empty stretch, so that clouds and cards never meet.
    static func travel(height: CGFloat) -> CGFloat { height + 230 }

    // MARK: Theme

    /// White panels in front of a sky that is still light: they wait until it is halfway.
    func choose(_ mode: ThemeMode) {
        let store = ThemeStore.shared
        let isDark = mode == .system ? store.systemIsDark : mode == .dark
        nextIsDark = isDark
        let wait = isDark == store.isDark || MotionPreference.isReduced ? 0 : 0.5
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [self] in
            guard nextIsDark == isDark else { return }
            store.setMode(mode)
            nextIsDark = nil
        }
    }

    // MARK: Keys

    /// Return or → goes on, ← back, Esc skips. Everything else waits for the library.
    func handleKey(_ event: NSEvent) -> Bool {
        guard overlays.onEscape == nil else { return false }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, !isLeaving else { return false }
        switch event.keyCode {
        case 36, 76, 124: if !event.isARepeat { next() }
        case 123: back()
        case 53: skip()
        default: return false
        }
        return true
    }

    // MARK: Samples

    /// Six pictures of this very sky.
    static let samples = ["Noon", "Afternoon", "Milky Way", "Golden hour", "Night clouds", "Cloud bank"]
        .compactMap { Bundle.main.url(forResource: $0, withExtension: "jpg") }
}

/// Moves the pages of the library while the sky leaves. A view of its own: the gallery's body must not follow it.
struct WelcomeLift: ViewModifier {
    let welcome: Welcome
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(y: (1 - welcome.lift) * Welcome.travel(height: height))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
}
