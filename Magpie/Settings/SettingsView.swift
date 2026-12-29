//
//  SettingsView.swift
//  Magpie
//
//  The settings: a frosted panel that stands on the bottom menu, which lists
//  their pages meanwhile (SettingsMenu). Closing on a click beside it is the
//  caller's (GalleryGridView). Pages are one file each in this folder.
//  (Design: Cape → "Settings and dialogs, Golden Gate" → C1, C4)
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

    var icon: MenuIcon {
        switch self {
        case .general: return .general
        case .appearance: return .appearance
        case .libraries: return .libraries
        case .providers: return .generate
        case .cli: return .agents
        case .about: return .about
        }
    }
}

/// Shared by the panel and the menu below it.
@Observable
final class SettingsState {
    var isOpen = false
    var tab: SettingsTab = .general
    @ObservationIgnored let overlays = SettingsOverlays()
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

    /// Stands on the bottom menu in the settings' place.
    private(set) var asked: Question?
    var question: Question? {
        get { asked }
        set { withAnimation(MagpieTheme.menuMotion) { asked = newValue } }
    }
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
    @Binding var tab: SettingsTab
    let overlays: SettingsOverlays
    let onLoadDemo: () -> Void
    let onDismiss: () -> Void

    @State private var store = AIProviderStore()
    @State private var detector = CLIAgentDetector()
    @State private var keyMonitor: Any?

    private static let shape = RoundedRectangle(cornerRadius: SettingsMetrics.radius, style: .continuous)

    var body: some View {
        page
            // Shrinks with small windows.
            .frame(maxWidth: SettingsMetrics.width, maxHeight: SettingsMetrics.height)
            .clipShape(Self.shape)
            .contentShape(Self.shape)
            // A click between the controls is not one beside the panel.
            .onTapGesture {}
            .floatingSurface(Self.shape, tint: FloatingMetrics.panelTint)
            .overlay { menuLayer }
            .coordinateSpace(name: SettingsOverlays.space)
            .environment(overlays)
            .onChange(of: tab) {
                overlays.menu = nil
                overlays.question = nil
            }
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

    // MARK: Page

    private var page: some View {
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tab.title) settings")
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
}

/// A page's sections, scrolling and fading out at the top.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsMetrics.pageInset)
                .padding(.top, 18)
                .padding(.bottom, 16)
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
