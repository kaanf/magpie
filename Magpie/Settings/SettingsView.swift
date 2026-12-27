//
//  SettingsView.swift
//  Magpie
//
//  The settings card in the middle of the window: a list of pages and the open
//  page beside it. The faded library behind it and closing on a click there are
//  the caller's (GalleryGridView). Pages are one file each in this folder.
//  (Design: Cape → "Redesign flow" → 18.1–18.9)
//

import SwiftUI
import AppKit

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, libraries, providers, cli, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .libraries: return "Libraries"
        case .providers: return "AI providers"
        case .cli: return "Agents"
        case .about: return "About"
        }
    }
}

/// What a page puts over the whole card, and who gets Esc before the card does.
@Observable
final class SettingsOverlays {
    struct OpenMenu {
        let entries: [MenuEntry]
        /// The button that opened it, in `SettingsOverlays.space`.
        let anchor: CGRect
    }

    static let space = "settingsCard"

    var question: Question?
    var menu: OpenMenu?
    /// Set while a page records a shortcut or renames something.
    @ObservationIgnored var onEscape: (() -> Void)?

    /// False when there was nothing left to close but the settings.
    func escape() -> Bool {
        if menu != nil {
            menu = nil
        } else if question != nil {
            question = nil
        } else if let onEscape {
            onEscape()
        } else {
            return false
        }
        return true
    }
}

struct SettingsView: View {
    let onLoadDemo: () -> Void
    let onDismiss: () -> Void

    @State private var tab: SettingsTab
    @State private var store = AIProviderStore()
    @State private var detector = CLIAgentDetector()
    @State private var overlays = SettingsOverlays()
    @State private var keyMonitor: Any?

    private static let size = CGSize(width: 760, height: 530)
    private static let shape = RoundedRectangle(cornerRadius: FloatingMetrics.panelRadius, style: .continuous)

    init(initialTab: SettingsTab, onLoadDemo: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        _tab = State(initialValue: initialTab)
        self.onLoadDemo = onLoadDemo
        self.onDismiss = onDismiss
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(ControlColor.line).frame(width: 0.5)
            page
        }
        // Shrinks with small windows (the caller adds the outer margin).
        .frame(maxWidth: Self.size.width, maxHeight: Self.size.height)
        .clipShape(Self.shape)
        .background { Self.shape.fill(ControlColor.card).elevation(.high) }
        .overlay { Self.shape.strokeBorder(MagpieTheme.floatingStroke, lineWidth: 0.5).allowsHitTesting(false) }
        .overlay { menuLayer }
        .overlay { questionLayer }
        .coordinateSpace(name: SettingsOverlays.space)
        .environment(overlays)
        .onAppear {
            #if DEBUG
            if let raw = UserDefaults.standard.string(forKey: "debugSettingsTab"), let debugTab = SettingsTab(rawValue: raw) { tab = debugTab }
            #endif
            // Esc works whichever control has the focus.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return event }   // 53 = Esc
                if !overlays.escape() { onDismiss() }
                return nil
            }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ControlColor.muted)
                .frame(height: 16)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            ForEach(SettingsTab.allCases) { item in
                ListRow(title: item.title, isSelected: item == tab) { tab = item }
            }
            Spacer(minLength: 12)
            Text("Magpie \(UpdateChecker.currentVersion)")
                .font(.system(size: 12))
                .foregroundStyle(ControlColor.muted)
                .padding(.horizontal, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(width: 156, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(ControlColor.sidebar)
    }

    // MARK: Page

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            if tab != .about {
                Text(tab.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ControlColor.ink)
                    .frame(height: 28)
                    .padding(.top, 20)
                    .padding(.horizontal, SettingsMetrics.pageInset)
                    .accessibilityAddTraits(.isHeader)
            }
            Group {
                switch tab {
                case .general: SettingsPage { GeneralSettingsView(onLoadDemo: onLoadDemo) }
                case .appearance: SettingsPage { AppearanceSettingsView() }
                case .libraries: SettingsPage { LibrariesSettingsView() }
                case .providers: SettingsPage { AIProvidersSettingsView(store: store) }
                case .cli: SettingsPage { AgentsSettingsView(detector: detector) }
                case .about: AboutSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            CloseButton(title: "Close settings", action: onDismiss)
                .padding(.top, 20)
                .padding(.trailing, 20)
        }
    }

    // MARK: Over the card

    @ViewBuilder private var menuLayer: some View {
        if let menu = overlays.menu {
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { overlays.menu = nil }
                MenuAnchorLayout(point: CGPoint(x: menu.anchor.maxX, y: menu.anchor.maxY)) {
                    MagpieMenu(entries: menu.entries) { overlays.menu = nil }
                }
            }
        }
    }

    private var questionLayer: some View {
        ZStack {
            if let question = overlays.question {
                Self.shape
                    .fill(ControlColor.card.opacity(0.7))
                    .onTapGesture { overlays.question = nil }
                QuestionCard(question: question) { overlays.question = nil }
                    .padding(24)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(MagpieTheme.menuMotion, value: overlays.question == nil)
    }
}

/// A page's sections, scrolling below its title and fading out there.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsMetrics.pageInset)
                .padding(.top, SettingsMetrics.sectionSpacing)
                .padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
                Color.black
            }
        }
    }
}
