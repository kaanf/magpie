//
//  SettingsView.swift
//  Magpie
//
//  The centered modal settings window (opened by the gear icon): a full-height
//  sidebar of tabs — General, Appearance, Libraries, AI Providers, CLI Agents (which also
//  hosts the MCP server), About — beside the page. The dimmed backdrop and
//  click-outside-to-close are provided by the caller (GalleryGridView). Esc
//  also closes it. Follows the app theme.
//

import SwiftUI
import AppKit
import SwiftData
import ServiceManagement
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, libraries, providers, cli, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:   return "General"
        case .appearance: return "Appearance"
        case .libraries: return "Libraries"
        case .providers: return "AI Providers"
        case .cli:       return "CLI Agents"
        case .about:     return "About"
        }
    }

    var subtitle: String {
        switch self {
        case .general:   return "Capturing, startup and the basics."
        case .appearance: return "How Magpie looks and moves."
        case .libraries: return "Each library keeps its own saves and collections."
        case .providers: return "Bring your own key. Keys stay in the macOS Keychain, never on disk."
        case .cli:       return "Let coding agents read your library through MCP."
        case .about:     return ""
        }
    }

    /// Fill of the glossy source-list tile.
    var tileColor: Color {
        switch self {
        case .general:   return Color(red: 0.52, green: 0.52, blue: 0.56)
        case .appearance: return Color(red: 0.16, green: 0.62, blue: 0.78)
        case .libraries: return Color(red: 0.96, green: 0.55, blue: 0.13)
        case .providers: return Color(red: 0.62, green: 0.35, blue: 0.96)
        case .cli:       return Color(red: 0.2, green: 0.2, blue: 0.23)
        case .about:     return Color(red: 0.3, green: 0.68, blue: 0.24)
        }
    }

    var icon: String {
        switch self {
        case .general:   return "gearshape"
        case .appearance: return "paintbrush"
        case .libraries: return "books.vertical"
        case .providers: return "sparkles"
        case .cli:       return "terminal"
        case .about:     return "info.circle"
        }
    }
}

// MARK: - Palette & shared pieces

/// Palette for the settings card (design 07). Dark values are the original
/// design; light values mirror them for the light theme.
enum SP {
    static let ink = MagpieTheme.gray(0.93)
    static let text2 = MagpieTheme.adaptive(light: Color(red: 66/255, green: 66/255, blue: 71/255),
                                            dark: Color(red: 189/255, green: 189/255, blue: 194/255))
    static let muted = MagpieTheme.adaptive(light: Color(red: 104/255, green: 104/255, blue: 110/255),
                                            dark: Color(red: 150/255, green: 150/255, blue: 156/255))
    static let faint = MagpieTheme.adaptive(light: Color(red: 160/255, green: 160/255, blue: 166/255),
                                            dark: Color(red: 95/255, green: 95/255, blue: 101/255))
    static let green = Color(red: 52/255, green: 199/255, blue: 89/255)
    static let greenText = MagpieTheme.adaptive(light: Color(red: 28/255, green: 130/255, blue: 64/255),
                                                dark: Color(red: 126/255, green: 226/255, blue: 160/255))
    static let blue = MagpieTheme.adaptive(light: Color(red: 40/255, green: 110/255, blue: 220/255),
                                           dark: Color(red: 162/255, green: 199/255, blue: 255/255))
    // Storage bar.
    static let storageImages = Color(red: 64/255, green: 140/255, blue: 246/255)
    static let storageVideos = Color(red: 143/255, green: 107/255, blue: 1)
    static let storageThumbs = Color(red: 246/255, green: 163/255, blue: 91/255)
    static let storageWeb = Color(white: 0.55)
}

/// One set of measurements for every settings tab, so rows, cards and buttons
/// line up from page to page.
enum SettingsMetrics {
    /// Height of every button, field, pop-up and segmented control.
    static let control: CGFloat = 28
    static let rowInset: CGFloat = 16
    static let sectionSpacing: CGFloat = 26
}

struct SettingsSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(SP.text2)
    }
}

/// A titled block: label (with optional trailing actions), a grouped card and
/// an optional footnote.
struct SettingsSection<Accessory: View, Content: View>: View {
    let title: String
    var footer: String?
    let accessory: Accessory
    let content: Content

    init(_ title: String, footer: String? = nil,
         @ViewBuilder accessory: () -> Accessory,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                SettingsSectionLabel(title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                accessory
            }
            .padding(.leading, 2)
            SettingsGroup { content }
            if let footer {
                Text(footer)
                    .font(.system(size: 12))
                    .foregroundStyle(SP.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 2)
            }
        }
    }
}

extension SettingsSection where Accessory == EmptyView {
    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, footer: footer, accessory: { EmptyView() }, content: content)
    }
}

/// Rounded group that holds rows separated by hairlines.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .background(AquaGroupBox())
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(MagpieTheme.fg(0.09))
            .frame(height: 0.5)
            .padding(.leading, SettingsMetrics.rowInset)
    }
}

/// Title/subtitle + trailing control. No icon: the text carries the meaning and
/// a column of identical grey circles only added noise.
struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(SP.ink)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(SP.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
    }
}

/// Aqua switch: when on, blue gel fills the whole track edge to edge; when off,
/// a recessed grey groove. The knob is a glossy white pearl. Used everywhere a
/// switch appears — directly as `GlassToggle`, or through `.toggleStyle(.aqua)`
/// for a labelled `Toggle`.
struct GlassToggle: View {
    @Binding var isOn: Bool
    var compact = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    private var width: CGFloat { compact ? 34 : 42 }
    private var height: CGFloat { compact ? 19 : 24 }
    private var knob: CGFloat { height - 4 }

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                offTrack
                    .opacity(isOn ? 0 : 1)
                onTrack
                    .opacity(isOn ? 1 : 0)
                pearl
                    .frame(width: knob, height: knob)
                    .padding(2)
            }
            .frame(width: width, height: height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }

    /// Blue gel poured into the groove. Not `AquaGel`: that one floats an inset
    /// white gloss over the blue, which on a track this small looked like the
    /// switch wasn't filled in. Here every layer runs to the rim.
    private var onTrack: some View {
        Capsule()
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 28/255, green: 98/255, blue: 222/255), location: 0),
                        .init(color: Color(red: 44/255, green: 128/255, blue: 246/255), location: 0.5),
                        .init(color: Color(red: 104/255, green: 190/255, blue: 1), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
                .shadow(.inner(color: MagpieTheme.aquaNavy.opacity(0.45), radius: 1.5, y: 1))
            )
            .overlay(
                Capsule().strokeBorder(Color(red: 14/255, green: 62/255, blue: 160/255).opacity(0.55), lineWidth: 0.5)
            )
    }

    /// The groove the knob sits in when off: slightly darker at the top, as if
    /// pressed into the surface.
    private var offTrack: some View {
        let dark = scheme == .dark
        return Capsule()
            .fill(
                LinearGradient(
                    colors: dark
                        ? [Color(white: 0.20), Color(white: 0.27)]
                        : [Color(white: 0.78), Color(white: 0.88)],
                    startPoint: .top, endPoint: .bottom)
                .shadow(.inner(color: .black.opacity(dark ? 0.5 : 0.22), radius: 1.5, y: 1))
            )
            .overlay(Capsule().strokeBorder(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.18), lineWidth: 0.5))
    }

    /// Glossy white knob: bright top, soft grey base, a thin rim and a drop shadow.
    private var pearl: some View {
        Circle()
            .fill(LinearGradient(colors: [.white, Color(white: 0.88)], startPoint: .top, endPoint: .bottom))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.3), radius: 1.2, y: 0.8)
    }
}

/// `Toggle(…) { label }.toggleStyle(.aqua)` — label on the left, Aqua switch on the right.
struct AquaToggleStyle: ToggleStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
            Spacer(minLength: 8)
            GlassToggle(isOn: configuration.$isOn, compact: compact)
        }
    }
}

extension ToggleStyle where Self == AquaToggleStyle {
    static var aqua: AquaToggleStyle { AquaToggleStyle() }
    static var aquaCompact: AquaToggleStyle { AquaToggleStyle(compact: true) }
}

/// Segmented control with equal segments; give it a `width` so controls in
/// neighbouring rows line up.
struct GlassSegmented<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value?
    var width: CGFloat = 306
    var body: some View {
        AquaSegmented(
            labels: options.map(\.0),
            selectedIndex: options.firstIndex { $0.1 == selection },
            height: SettingsMetrics.control,
            fill: true
        ) { i in
            withAnimation(MagpieTheme.uiMotion) { selection = options[i].1 }
        }
        .frame(width: width)
    }
}

/// Secondary push button. Dims itself when disabled.
struct GhostPillButton: View {
    let title: String
    var height: CGFloat = SettingsMetrics.control
    var icon: String? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            }
            .aquaSecondaryInk()
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(AquaSecondaryCapsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
        .fixedSize()
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Primary push button (blue gel). Dims itself when disabled.
struct GelPillButton: View {
    let title: String
    var height: CGFloat = SettingsMetrics.control
    var icon: String? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(MagpieTheme.accentGlassInk)
            .aquaInk()
            .padding(.horizontal, 16)
            .frame(height: height)
            .background(AccentGlassCapsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
        .fixedSize()
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Status light + label, plain text on the card (never looks like a button).
struct StatusLine: View {
    let text: String
    var tint: Color = SP.greenText
    var dot: Color = SP.green
    var body: some View {
        HStack(spacing: 6) {
            AquaLED(color: dot, size: 8, glow: false)
            Text(text).font(.system(size: 12)).foregroundStyle(tint).lineLimit(1)
        }
    }
}

/// Small neutral tag beside a title ("Current", "Legacy", "Default").
private struct SettingsBadge: View {
    let text: String
    var green = false
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(green ? SP.greenText : SP.muted)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(green ? SP.green.opacity(0.14) : MagpieTheme.fg(0.07)))
            .fixedSize()
    }
}

// MARK: - Shell

struct SettingsView: View {
    let onLoadDemo: () -> Void
    let onImportClaude: () -> String
    let onDismiss: () -> Void

    @State private var tab: SettingsTab

    init(
        initialTab: SettingsTab = .general,
        onLoadDemo: @escaping () -> Void,
        onImportClaude: @escaping () -> String,
        onDismiss: @escaping () -> Void
    ) {
        _tab = State(initialValue: initialTab)
        self.onLoadDemo = onLoadDemo
        self.onImportClaude = onImportClaude
        self.onDismiss = onDismiss
    }
    @State private var store = AIProviderStore()
    @State private var detector = CLIAgentDetector()
    @State private var keyMonitor: Any?

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        // Golden Gate window: the source list runs the full height with the
        // window controls on top of it; the page title sits over the content.
        // Shrinks with small app windows (the caller adds the outer margin).
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(MagpieTheme.fg(0.12)).frame(width: 0.5)
            content
        }
        .frame(maxWidth: 860, maxHeight: 640)
        .background(MagpieTheme.adaptive(light: Color(white: 0.965), dark: Color(red: 30/255, green: 30/255, blue: 33/255)))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(MagpieTheme.fg(0.2), lineWidth: 0.5)
        )
        .elevation(.high)
        .onExitCommand { onDismiss() }
        // Esc closes the window regardless of which control has focus.
        .onAppear {
            #if DEBUG
            if let raw = UserDefaults.standard.string(forKey: "debugSettingsTab"), let t = SettingsTab(rawValue: raw) { tab = t }
            #endif
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 { onDismiss(); return nil }   // 53 = Esc
                return event
            }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    /// Full-height source list; the selected row is the classic Aqua blue bar
    /// (the one place besides menus where selection is blue).
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            AquaTrafficLights(onClose: onDismiss)
                .fixedSize()
                .padding(.leading, 8)
                .frame(height: 24)
                .padding(.bottom, 14)
            ForEach(SettingsTab.allCases) { item in
                tabButton(item)
            }
            Spacer(minLength: 12)
            Text("Magpie \(shortVersion)")
                .font(.system(size: 11.5))
                .foregroundStyle(SP.muted)
                .padding(.leading, 8)
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(width: 200, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(MagpieTheme.adaptive(light: Color(red: 0.918, green: 0.922, blue: 0.933), dark: Color(white: 0.15)))
    }

    private func tabButton(_ item: SettingsTab) -> some View {
        let on = tab == item
        return Button {
            tab = item
        } label: {
            HStack(spacing: 9) {
                SourceListTile(icon: item.icon, color: item.tileColor)
                Text(item.title)
                    .font(.system(size: 13, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Color.white : SP.ink)
                    .shadow(color: on ? MagpieTheme.aquaNavy.opacity(0.4) : .clear, radius: 0, y: -0.5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background { if on { AquaHighlightBar(shape: RoundedRectangle(cornerRadius: 8, style: .continuous)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var content: some View {
        VStack(spacing: 0) {
            if tab != .about {
                // Stays put while the page scrolls.
                VStack(alignment: .leading, spacing: 3) {
                    Text(tab.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(SP.ink)
                    Text(tab.subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(SP.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 14)

                Rectangle().fill(MagpieTheme.fg(0.09)).frame(height: 0.5)
            }

            if tab == .about {
                AboutSettingsView()
            } else {
                ScrollView {
                    Group {
                        switch tab {
                        case .general:   GeneralSettingsView(onLoadDemo: onLoadDemo)
                        case .appearance: AppearanceSettingsView()
                        case .libraries: LibrariesSettingsView()
                        case .providers: AIProvidersSettingsView(store: store)
                        case .cli:       CLIAgentsSettingsView(detector: detector)
                        case .about:     EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 20)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.never)
                .id(tab)   // every page opens at its top
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - General

/// Grid density presets map onto the library's column count.
enum GridDensity {
    static let key = "gridColumns"
    static let options: [(String, Double)] = [("Compact", 5), ("Comfortable", 4), ("Large", 3)]
}

/// Turns the Safari extension's local bridge on/off and opens Safari's
/// extension settings so the user can enable "Magpie" there.
private struct SafariExtensionRow: View {
    @AppStorage(BrowserExtensionBridge.enabledKey) private var enabled = true
    private var bridge: BrowserExtensionBridge { .shared }

    private var subtitle: String {
        if !enabled { return "Off — Safari can't save to Magpie" }
        if let error = bridge.lastError { return error }
        return "Right-click any image in Safari → Save Image to Magpie"
    }

    var body: some View {
        SettingsRow(title: "Save from Safari", subtitle: subtitle) {
            HStack(spacing: 12) {
                if enabled {
                    GhostPillButton(title: "Set up in Safari…") {
                        BrowserExtensionBridge.openSafariExtensionSettings()
                    }
                }
                GlassToggle(isOn: Binding(get: { enabled }, set: { on in
                    enabled = on
                    BrowserExtensionBridge.shared.apply(enabled: on)
                }))
                .accessibilityLabel("Save from Safari")
            }
        }
    }
}

struct GeneralSettingsView: View {
    let onLoadDemo: () -> Void

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            SettingsSection("Capture") {
                QuickCaptureRow()
                SettingsDivider()
                SafariExtensionRow()
            }

            SettingsSection("App") {
                SettingsRow(title: "Open at login",
                            subtitle: loginError ?? "Start Magpie when you log in") {
                    GlassToggle(isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                        .accessibilityLabel("Open at login")
                }
                SettingsDivider()
                SettingsRow(title: "Demo content", subtitle: "Fill the library with sample saves") {
                    GhostPillButton(title: "Load demo", action: onLoadDemo)
                }
                // Clearing the cache lives in Libraries → storage card, next
                // to the sizes it frees.
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change this: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// Screenshot hotkey: key caps you click to re-record, plus an on/off switch.
/// Writes the same AppStorage keys ContentView watches to (re)register it.
private struct QuickCaptureRow: View {
    @AppStorage("screenshotHotKeyEnabled") private var enabled = true
    @AppStorage("screenshotHotKeyCode") private var keyCode = 26
    @AppStorage("screenshotHotKeyModifiers") private var modifiers = 768
    @AppStorage("screenshotHotKeyDisplay") private var display = "⌘⇧7"

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        SettingsRow(title: "Quick capture",
                    subtitle: isRecording ? "Press the new shortcut… (Esc cancels)" : "Grab any part of the screen into Unsorted") {
            HStack(spacing: 12) {
                Button {
                    isRecording ? stopRecording() : startRecording()
                } label: {
                    HStack(spacing: 4) {
                        if isRecording {
                            keycap("…")
                        } else {
                            ForEach(Array(display.enumerated()), id: \.offset) { _, ch in keycap(String(ch)) }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.4)
                .help("Click, then press a new shortcut")

                GlassToggle(isOn: $enabled)
                    .accessibilityLabel("Quick capture")
            }
        }
        .onDisappear { stopRecording() }
    }

    private func keycap(_ label: String) -> some View {
        Text(label.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isRecording ? SP.blue : MagpieTheme.gray(0.87))
            .frame(minWidth: 24, minHeight: 24)
            .padding(.horizontal, label.count > 1 ? 7 : 0)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MagpieTheme.fg(0.08)))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isRecording ? SP.blue.opacity(0.7) : MagpieTheme.fg(0.10), lineWidth: isRecording ? 1 : 0.5)
            )
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == 53 { stopRecording(); return nil }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard !flags.isEmpty else { return nil }   // never a bare key
            let carbon = HotKeyModifiers.carbon(from: flags)
            keyCode = Int(event.keyCode)
            modifiers = carbon
            display = HotKeyModifiers.displayString(carbonModifiers: carbon, keyLabel: event.charactersIgnoringModifiers ?? "")
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }
}

// MARK: - Appearance

struct AppearanceSettingsView: View {
    @AppStorage(GridDensity.key) private var gridColumns: Double = 4
    @AppStorage("uiZoom") private var uiZoom: Double = 1.0
    @AppStorage(MotionPreference.key) private var reduceMotion = MotionPreference.system.rawValue
    @AppStorage(MotionPreference.dustKey) private var dustOn = true

    /// Reads and writes the theme's single source of truth (ThemeStore).
    private var themeSelection: Binding<String?> {
        Binding(
            get: { ThemeStore.shared.mode.rawValue },
            set: { value in
                guard let value, let mode = ThemeMode(rawValue: value) else { return }
                ThemeStore.shared.setMode(mode)
            }
        )
    }

    private var densitySelection: Binding<Double?> {
        Binding(get: { gridColumns }, set: { if let v = $0 { gridColumns = v } })
    }

    private var motionSelection: Binding<String?> {
        Binding(get: { reduceMotion }, set: { if let v = $0 { reduceMotion = v } })
    }

    var body: some View {
        let reduced = MotionPreference.isReduced
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            SettingsSection("Look") {
                SettingsRow(title: "Theme", subtitle: "System follows your Mac") {
                    GlassSegmented(options: [("System", "system"), ("Light", "light"), ("Dark", "dark")], selection: themeSelection)
                }
                SettingsDivider()
                SettingsRow(title: "Grid density", subtitle: "Size of cards in the library") {
                    GlassSegmented(options: GridDensity.options, selection: densitySelection)
                }
                SettingsDivider()
                SettingsRow(title: "Interface size", subtitle: "Also ⌘+ and ⌘−. ⌘0 resets.") {
                    HStack(spacing: 8) {
                        if zoomPercent != 100 {
                            GhostPillButton(title: "Reset") { uiZoom = 1 }
                        }
                        AquaSegmented(labels: ["−", "\(zoomPercent)%", "+"], selectedIndex: nil,
                                      height: SettingsMetrics.control) { i in
                            if i != 1 { step(i == 0 ? -10 : 10) }
                        }
                    }
                }
            }

            SettingsSection("Motion") {
                SettingsRow(title: "Reduce motion", subtitle: "System follows your Mac") {
                    GlassSegmented(options: [("System", "system"), ("On", "on"), ("Off", "off")], selection: motionSelection)
                }
                SettingsDivider()
                SettingsRow(title: "Dust effect",
                            subtitle: reduced ? "Paused while motion is reduced" : "Deleted cards crumble away") {
                    GlassToggle(isOn: $dustOn)
                        .disabled(reduced)
                        .accessibilityLabel("Dust effect")
                }
            }
        }
    }

    private var zoomPercent: Int { Int((uiZoom * 100).rounded()) }

    /// Same steps and limits as the View menu's Zoom In / Zoom Out.
    private func step(_ delta: Int) {
        uiZoom = Double(min(max(zoomPercent + delta, 70), 160)) / 100
    }
}

// MARK: - Libraries

/// Full library management: list every library, switch, export any to a ZIP,
/// rename, delete, create new, import. Self-contained — reads/writes SwiftData
/// directly and changes the active library via the shared AppStorage key.
struct LibrariesSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @AppStorage("activeLibraryID") private var activeLibraryIDString = ""

    @AppStorage(TrashCleaner.daysKey) private var trashDays = 0
    private static let trashOptions = [("Never", 0), ("After 7 days", 7), ("After 30 days", 30), ("After 90 days", 90)]

    @State private var renamingID: UUID?
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool
    @State private var pendingDelete: Library?
    @State private var storage: LibraryStorage?
    @State private var isClearingCache = false
    @State private var cacheCleared = false

    private var activeID: UUID? { UUID(uuidString: activeLibraryIDString) }
    private var activeLibrary: Library? { libraries.first { $0.id == activeID } ?? libraries.first }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            let counts = itemCounts()
            SettingsSection("Your libraries") {
                GhostPillButton(title: "Import .zip…", action: importLibrary)
                GelPillButton(title: "New library", icon: "plus", action: createLibrary)
            } content: {
                ForEach(Array(libraries.enumerated()), id: \.element.id) { index, library in
                    if index > 0 { SettingsDivider() }
                    libraryRow(library, count: counts[library.id] ?? 0)
                }
            }

            NewSavesSection(library: activeLibrary)

            SettingsSection("Trash", footer: "Checked each time Magpie opens. Covers every library.") {
                SettingsRow(title: "Empty automatically", subtitle: "Deletes trashed items and their files for good") {
                    SettingsPopUp(title: Self.trashOptions.first { $0.1 == trashDays }?.0 ?? "Never") {
                        ForEach(Self.trashOptions, id: \.1) { label, days in
                            Button { trashDays = days } label: {
                                if days == trashDays { Label(label, systemImage: "checkmark") } else { Text(label) }
                            }
                        }
                    }
                }
            }

            SettingsSection("Storage for \(activeLibrary?.name ?? "this library")") {
                storageCard
            }
        }
        .task(id: activeLibraryIDString) { await loadStorage() }
        .confirmationDialog(
            "Delete “\(pendingDelete?.name ?? "")”? Its saves and collections are permanently removed.",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Library", role: .destructive) {
                if let lib = pendingDelete { deleteLibrary(lib) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }

    private func libraryRow(_ library: Library, count: Int) -> some View {
        let isActive = library.id == activeLibrary?.id
        return HStack(spacing: 12) {
            avatar(for: library, isActive: isActive)

            VStack(alignment: .leading, spacing: 2) {
                if renamingID == library.id {
                    TextField("Library name", text: $renameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SP.ink)
                        .focused($renameFocused)
                        .onSubmit { commitRename(library) }
                        .onExitCommand { renamingID = nil }
                        .padding(.horizontal, 7)
                        .frame(height: 24)
                        .aquaField(focused: renameFocused)
                } else {
                    HStack(spacing: 8) {
                        Text(library.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(SP.ink)
                            .lineLimit(1)
                        if isActive { SettingsBadge(text: "Current", green: true) }
                    }
                }
                Text("\(count) \(count == 1 ? "save" : "saves") · Created \(library.dateCreated.formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 12))
                    .foregroundStyle(SP.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !isActive {
                GhostPillButton(title: "Open") { switchTo(library) }
            }

            Menu {
                if !isActive { Button("Open") { switchTo(library) } }
                Button("Rename") { startRename(library) }
                Button("Export as .zip…") { exportLibrary(library) }
                Divider()
                Button("Delete…", role: .destructive) { pendingDelete = library }
                    .disabled(libraries.count <= 1)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SP.text2)
                    .frame(width: SettingsMetrics.control, height: SettingsMetrics.control)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More actions for \(library.name)")
        }
        .padding(.leading, SettingsMetrics.rowInset)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if !isActive { switchTo(library) } }
    }

    @ViewBuilder private func avatar(for library: Library, isActive: Bool) -> some View {
        let palettes: [(Color, Color)] = [
            (Color(red: 91/255, green: 140/255, blue: 1), Color(red: 143/255, green: 107/255, blue: 1)),
            (Color(red: 246/255, green: 163/255, blue: 91/255), Color(red: 227/255, green: 93/255, blue: 155/255)),
            (Color(red: 52/255, green: 199/255, blue: 140/255), Color(red: 40/255, green: 140/255, blue: 200/255)),
        ]
        // Keyed by id, not `hashValue` (reseeded every launch): the color stays.
        let p = palettes[Int(library.id.uuid.0) % palettes.count]
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if isActive {
            Image("BrandIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .clipShape(shape)
        } else {
            Text(String(library.name.prefix(1)).uppercased())
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(shape.fill(LinearGradient(colors: [p.0, p.1], startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
    }

    @ViewBuilder private var storageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(storage.map { ByteCountFormatter.string(fromByteCount: $0.total, countStyle: .file) } ?? "…")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(SP.ink)
                Text("on this Mac").font(.system(size: 12)).foregroundStyle(SP.muted)
                Spacer()
                GhostPillButton(title: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([FileManagerHelper.assetsDirectory])
                }
            }

            GeometryReader { geo in
                let s = storage ?? LibraryStorage(images: 0, videos: 0, thumbnails: 0, webCache: 0)
                let total = max(Double(s.total), 1)
                HStack(spacing: 1) {
                    segment(s.images, total, geo.size.width, SP.storageImages)
                    segment(s.videos, total, geo.size.width, SP.storageVideos)
                    segment(s.thumbnails, total, geo.size.width, SP.storageThumbs)
                    segment(s.webCache, total, geo.size.width, SP.storageWeb)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 12)
            .background(MagpieTheme.fg(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            FlowLayout(spacing: 14) {
                legend("Images", storage?.images, SP.storageImages)
                legend("Videos", storage?.videos, SP.storageVideos)
                legend("Thumbnails", storage?.thumbnails, SP.storageThumbs)
                legend("Web cache", storage?.webCache, SP.storageWeb)
            }
        }
        .padding(SettingsMetrics.rowInset)

        SettingsDivider()

        // Cache: the two rebuildable segments above, cleared in one go.
        SettingsRow(title: cacheTitle,
                    subtitle: cacheCleared ? "Cleared. Rebuilds as you browse."
                                           : "Thumbnails and web pages. Your files stay.") {
            GhostPillButton(title: isClearingCache ? "Clearing…" : "Clear cache") { clearCache() }
                .disabled(isClearingCache || (cacheBytes ?? 0) == 0)
        }
    }

    /// Thumbnails + web cache: everything "Clear cache" frees.
    private var cacheBytes: Int64? {
        storage.map { $0.thumbnails + $0.webCache }
    }

    private var cacheTitle: String {
        guard let bytes = cacheBytes else { return "Cache" }
        return "Cache · " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func clearCache() {
        guard !isClearingCache else { return }
        isClearingCache = true
        Task {
            await AppCache.clear()
            await loadStorage() // show the freed space
            isClearingCache = false
            withAnimation(MagpieTheme.uiMotion) { cacheCleared = true }
        }
    }

    private func segment(_ bytes: Int64, _ total: Double, _ width: CGFloat, _ color: Color) -> some View {
        Rectangle().fill(color).frame(width: bytes > 0 ? max(3, width * CGFloat(Double(bytes) / total)) : 0)
    }

    @ViewBuilder private func legend(_ label: String, _ bytes: Int64?, _ color: Color) -> some View {
        if bytes != 0 {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(label) \(bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")")
                .font(.system(size: 12))
                .foregroundStyle(SP.text2)
        }
        }
    }

    // MARK: Storage

    struct LibraryStorage: Equatable {
        var images: Int64
        var videos: Int64
        var thumbnails: Int64
        var webCache: Int64
        var total: Int64 { images + videos + thumbnails + webCache }
    }

    private func loadStorage() async {
        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        let libID = activeLibrary?.id
        // (path, isVideo) for the active library's files.
        let files: [(String, Bool)] = all
            .filter { $0.libraryID == libID && !$0.isDeleted && !$0.relativeFilePath.isEmpty }
            .map { ($0.relativeFilePath, $0.assetType == .video) }
        let webCacheDir = WebCache.directory
        let result = await Task.detached(priority: .utility) { () -> LibraryStorage in
            let fm = FileManager.default
            func size(_ url: URL) -> Int64 {
                (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize).map { Int64($0) } ?? 0
            }
            var images: Int64 = 0, videos: Int64 = 0
            for (path, isVideo) in files {
                let bytes = size(FileManagerHelper.absolutePath(for: path))
                if isVideo { videos += bytes } else { images += bytes }
            }
            func folderSize(_ dir: URL) -> Int64 {
                var total: Int64 = 0
                if let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) {
                    for case let url as URL in e { total += size(url) }
                }
                return total
            }
            return LibraryStorage(images: images, videos: videos,
                                  thumbnails: folderSize(ThumbnailPipeline.directory),
                                  webCache: folderSize(webCacheDir))
        }.value
        withAnimation(MagpieTheme.uiMotion) { storage = result }
    }

    // MARK: Actions

    private func itemCounts() -> [UUID: Int] {
        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        var counts: [UUID: Int] = [:]
        for asset in all where !asset.isDeleted && !asset.isTrash && asset.isShownInApp {
            if let id = asset.libraryID { counts[id, default: 0] += 1 }
        }
        return counts
    }

    private func createLibrary() {
        let lib = Library(name: LibraryManager.uniqueName("New Library", context: modelContext))
        modelContext.insert(lib)
        activeLibraryIDString = lib.id.uuidString
        startRename(lib)
    }

    private func switchTo(_ library: Library) {
        guard library.id != activeID else { return }
        activeLibraryIDString = library.id.uuidString
    }

    private func startRename(_ library: Library) {
        renameText = library.name
        renamingID = library.id
        DispatchQueue.main.async { renameFocused = true }
    }

    private func commitRename(_ library: Library) {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let clash = libraries.contains {
                $0.id != library.id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
            }
            library.name = clash ? LibraryManager.uniqueName(trimmed, context: modelContext) : trimmed
        }
        renamingID = nil
        renameText = ""
    }

    private func deleteLibrary(_ library: Library) {
        guard libraries.count > 1 else { return }   // never delete the last library
        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        for asset in all where asset.libraryID == library.id {
            if !asset.relativeFilePath.isEmpty {
                FileManagerHelper.deleteFile(relativePath: asset.relativeFilePath)
                ImageCache.shared.removeCachedImages(for: asset.relativeFilePath)
            }
            modelContext.delete(asset)
        }
        let collections = (try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? []
        for collection in collections where collection.libraryID == library.id {
            modelContext.delete(collection)
        }
        let wasActive = library.id == activeID
        let fallback = libraries.first { $0.id != library.id }
        modelContext.delete(library)
        if wasActive, let fallback { activeLibraryIDString = fallback.id.uuidString }
    }

    private func exportLibrary(_ library: Library) {
        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        let libAssets = all.filter { $0.libraryID == library.id && !$0.isDeleted && !$0.isTrash }
        let collections = ((try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? [])
            .filter { $0.libraryID == library.id }
            .map(\.name)
        LibraryArchive.export(libraryName: library.name, assets: libAssets, collections: collections)
    }

    private func importLibrary() {
        let panel = NSOpenPanel()
        panel.title = "Import Library"
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let library = try LibraryArchive.importArchive(from: url, context: modelContext)
            activeLibraryIDString = library.id.uuidString
        } catch {
            let alert = NSAlert()
            alert.messageText = "Import failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}

/// Pop-up menu in the settings size; every one is equally wide.
private struct SettingsPopUp<Items: View>: View {
    let title: String
    @ViewBuilder var items: Items

    var body: some View {
        Menu { items } label: {
            AquaPopUpLabel(title: title, height: SettingsMetrics.control, fontSize: 12.5, expand: true)
                .frame(width: 180)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Where in-app saves land in the open library, and whether AI tags them.
private struct NewSavesSection: View {
    let library: Library?
    @Query(sort: \AssetCollection.name) private var allCollections: [AssetCollection]
    @AppStorage(NewSaves.autoTagKey) private var autoTag = false
    @AppStorage(AIFeatures.autoTagKey) private var visionOn = true
    @State private var targetID: String?
    @State private var providerName: String?

    private var collections: [AssetCollection] { allCollections.filter { $0.libraryID == library?.id } }
    private var target: AssetCollection? { collections.first { $0.id.uuidString == targetID } }
    private var canTag: Bool { visionOn && providerName != nil }

    private var tagSubtitle: String {
        if !visionOn { return "Turn on Vision auto-tag in AI Providers first" }
        guard let providerName else { return "Set a default provider in AI Providers first" }
        return "\(providerName) looks at each new image and tags it"
    }

    var body: some View {
        SettingsSection("New saves", footer: "For drops, imports, pastes, screenshots and links. Safari has its own choices.") {
            SettingsRow(title: "Save to", subtitle: "In \(library?.name ?? "this library")") {
                SettingsPopUp(title: target?.name ?? "Unsorted") {
                    choice("Unsorted", id: nil)
                    if !collections.isEmpty { Divider() }
                    ForEach(collections) { choice($0.name, id: $0.id.uuidString) }
                }
            }
            SettingsDivider()
            SettingsRow(title: "Auto-tag", subtitle: tagSubtitle) {
                GlassToggle(isOn: $autoTag)
                    .disabled(!canTag)
                    .accessibilityLabel("Auto-tag new saves")
            }
        }
        .onAppear { providerName = AIClient.resolveDefault() == nil ? nil : defaultProviderName }
        .task(id: library?.id) {
            targetID = UserDefaults.standard.string(forKey: NewSaves.collectionKey(for: library?.id))
        }
    }

    private var defaultProviderName: String {
        AIProviderStore().defaultProviderID.flatMap(AIProvider.provider(id:)).map(ProviderBrand.shortName) ?? "AI"
    }

    private func choice(_ name: String, id: String?) -> some View {
        Button {
            targetID = id
            UserDefaults.standard.set(id, forKey: NewSaves.collectionKey(for: library?.id))
        } label: {
            if id == target?.id.uuidString { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }
}

// MARK: - AI Providers

/// Per-feature switches for AI. Read where each feature is offered.
enum AIFeatures {
    static let variationKey = "ai.feature.variation"
    static let autoTagKey = "ai.feature.autotag"
    static let briefKey = "ai.feature.brief"
}

struct AIProvidersSettingsView: View {
    let store: AIProviderStore
    @State private var selectedID: String = ""
    @AppStorage(AIFeatures.variationKey) private var variationOn = true
    @AppStorage(AIFeatures.autoTagKey) private var autoTagOn = true
    @AppStorage(AIFeatures.briefKey) private var briefOn = true

    /// Pill order from the design.
    private static let order = ["anthropic", "claudecode", "openai", "gemini", "openrouter", "xai", "deepseek", "mistral", "ollama"]
    private var providers: [AIProvider] {
        Self.order.compactMap(AIProvider.provider(id:)) + AIProvider.all.filter { !Self.order.contains($0.id) }
    }
    private var selected: AIProvider? {
        AIProvider.provider(id: selectedID) ?? providers.first
    }
    private var defaultName: String? {
        store.defaultProviderID.flatMap(AIProvider.provider(id:)).map(ProviderBrand.shortName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel("Provider")
                    .padding(.leading, 2)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(providers) { provider in
                        ProviderTile(
                            provider: provider,
                            isSelected: provider.id == selected?.id,
                            isConnected: isConnected(provider),
                            isDefault: provider.id == store.defaultProviderID
                        ) {
                            selectedID = provider.id
                            Task { await store.refreshModelsIfNeeded(provider) }
                        }
                    }
                }

                if let provider = selected {
                    ProviderDetailCard(provider: provider, store: store)
                        .id(provider.id)
                        .padding(.top, 3)
                }
            }

            SettingsSection(
                "AI features",
                footer: defaultName.map { "These use \($0), your default provider." }
                    ?? "Set a default provider above to use these."
            ) {
                SettingsRow(title: "Generate variation", subtitle: "New takes on any image") {
                    GlassToggle(isOn: $variationOn).accessibilityLabel("Generate variation")
                }
                SettingsDivider()
                SettingsRow(title: "Vision auto-tag", subtitle: "Tags from what's in the picture") {
                    GlassToggle(isOn: $autoTagOn).accessibilityLabel("Vision auto-tag")
                }
                SettingsDivider()
                SettingsRow(title: "Sharpen brief", subtitle: "Polish the export goal") {
                    GlassToggle(isOn: $briefOn).accessibilityLabel("Sharpen brief")
                }
            }
        }
        .onAppear {
            if selectedID.isEmpty { selectedID = store.defaultProviderID ?? "anthropic" }
        }
    }

    private func isConnected(_ provider: AIProvider) -> Bool {
        if case .success = store.result(for: provider) { return true }
        return provider.kind.needsKey && store.hasKey(provider)
    }
}

/// Short labels for the provider tiles.
enum ProviderBrand {
    static func shortName(_ p: AIProvider) -> String {
        switch p.id {
        case "gemini": return "Gemini"
        case "xai": return "xAI"
        case "ollama": return "Ollama"
        case "claudecode": return "Claude Code"
        default: return p.displayName
        }
    }
}

/// A brand logo from the asset catalog (`Logos/`). Single-colour marks are
/// template images, so they follow the theme's ink.
private struct BrandLogo: View {
    let name: String
    var size: CGFloat = 20

    var body: some View {
        Image("Logos/\(name)")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .foregroundStyle(SP.ink)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// One cell of the provider picker. All cells share a size, so nine providers
/// read as a tidy grid; the selected one gets a graphite ring, never blue.
private struct ProviderTile: View {
    let provider: AIProvider
    let isSelected: Bool
    let isConnected: Bool
    let isDefault: Bool
    let action: () -> Void
    @State private var hovering = false

    private var note: String? {
        if isDefault { return "Default" }
        if provider.id == "ollama" { return "Local" }
        return nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                BrandLogo(name: provider.id)
                Text(ProviderBrand.shortName(provider))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(SP.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let note {
                    Text(note).font(.system(size: 11)).foregroundStyle(isSelected ? SP.text2 : SP.muted).fixedSize()
                }
                if isConnected { AquaLED(color: SP.green, size: 8, glow: false) }
            }
            .padding(.leading, 9)
            .padding(.trailing, 11)
            .frame(height: 38)
            .background {
                AquaGroupBox(cornerRadius: 9)
                    .overlay(shape.fill(MagpieTheme.fg(isSelected ? 0.05 : hovering ? 0.03 : 0)))
                    .overlay {
                        if isSelected { shape.strokeBorder(MagpieTheme.gray(0.62), lineWidth: 2) }
                    }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(isConnected ? "\(provider.displayName) · connected" : provider.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The one configuration card under the pills: key (or server URL), model,
/// connection status, test and "Set as default".
private struct ProviderDetailCard: View {
    let provider: AIProvider
    let store: AIProviderStore

    @State private var keyDraft = ""
    @State private var showKey = false
    @State private var editingKey = false
    @FocusState private var keyFocused: Bool

    private var isDefault: Bool { store.defaultProviderID == provider.id }
    private var isTesting: Bool { if case .testing = store.result(for: provider) { return true }; return false }

    var body: some View {
        SettingsGroup {
            HStack(spacing: 12) {
                BrandLogo(name: provider.id, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SP.ink)
                        .lineLimit(1)
                    status
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                GhostPillButton(title: "Test") { Task { await store.test(provider) } }
                    .disabled(!store.isConfigured(provider) || isTesting)
                    .help("Check the connection and load models")
                if isDefault {
                    // A state, not an action: stays quiet.
                    GhostPillButton(title: "Default", icon: "checkmark") { store.defaultProviderID = nil }
                        .help("This provider powers AI features. Click to unset.")
                } else {
                    GelPillButton(title: "Set as default") { store.defaultProviderID = provider.id }
                        .disabled(!store.isConfigured(provider))
                        .help("Use this provider for AI features")
                }
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, 12)

            SettingsDivider()

            VStack(alignment: .leading, spacing: 12) {
                if provider.kind == .claudeCode {
                    claudeCodeInfo
                } else if provider.kind.needsKey {
                    formRow("API key") { keyField }
                } else {
                    formRow("Server URL") { baseURLField }
                }
                formRow("Model") { modelField }
            }
            .padding(SettingsMetrics.rowInset)
        }
        .onAppear { editingKey = !store.hasKey(provider) }
    }

    /// Label column + control, so every field starts and ends on the same line.
    private func formRow<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(SP.text2)
                .frame(width: 76, alignment: .leading)
            field()
        }
    }

    private func pillField(focused: Bool = false) -> some View {
        AquaFieldBezel(shape: RoundedRectangle(cornerRadius: 6, style: .continuous), focused: focused)
    }

    private var maskedKey: String {
        let key = store.apiKey(for: provider)
        guard key.count > 8 else { return String(repeating: "•", count: max(key.count, 8)) }
        let dash = key.firstIndex(of: "-").map { key.distance(from: key.startIndex, to: $0) + 1 } ?? 3
        let prefixLength = key.count > 14 ? min(7, dash + 4) : 3
        return String(key.prefix(prefixLength)) + String(repeating: "•", count: 14) + String(key.suffix(4))
    }

    @ViewBuilder private var keyField: some View {
        HStack(spacing: 6) {
            if store.hasKey(provider) && !editingKey {
                Text(showKey ? store.apiKey(for: provider) : maskedKey)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(MagpieTheme.gray(0.87))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { editingKey = true; keyDraft = ""; keyFocused = true }
                    .help("Double-click to replace the key")
            } else {
                Group {
                    if showKey { TextField("", text: $keyDraft) } else { SecureField("", text: $keyDraft) }
                }
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(MagpieTheme.gray(0.87))
                .focused($keyFocused)
                .overlay(alignment: .leading) {
                    if keyDraft.isEmpty {
                        Text(keyPlaceholder).font(.system(size: 13)).foregroundStyle(SP.muted)
                            .lineLimit(1).allowsHitTesting(false)
                    }
                }
                .onSubmit(saveKey)
            }

            Button { showKey.toggle() } label: {
                Image(systemName: showKey ? "eye.slash" : "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(SP.muted)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showKey ? "Hide key" : "Show key")
            .accessibilityLabel(showKey ? "Hide key" : "Show key")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: SettingsMetrics.control)
        .background(pillField(focused: keyFocused))

        // The field's one next step, always in the same place.
        if !keyDraft.isEmpty {
            GhostPillButton(title: "Save key", action: saveKey)
        } else if store.hasKey(provider) && !editingKey {
            GhostPillButton(title: "Remove") { store.setAPIKey("", for: provider); editingKey = true }
        } else if store.hasKey(provider) {
            GhostPillButton(title: "Cancel") { editingKey = false; keyDraft = "" }
        } else if let url = URL(string: provider.docsURL) {
            GhostPillButton(title: "Get a key", icon: "arrow.up.right") { NSWorkspace.shared.open(url) }
        }
    }

    private var keyPlaceholder: String {
        provider.keyPrefixHint.isEmpty ? "Paste API key" : "Paste API key (\(provider.keyPrefixHint)…)"
    }

    private func saveKey() {
        let trimmed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.setAPIKey(trimmed, for: provider)
        keyDraft = ""; editingKey = false; showKey = false
        // Saved a key → immediately pull the models it can use.
        Task { await store.refreshModels(provider) }
    }

    /// Claude Code has no key: it uses the account the user signed in with in
    /// the `claude` CLI. Explain that instead of showing a key field.
    @ViewBuilder private var claudeCodeInfo: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Uses your Claude Pro or Max sign-in. No API key.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SP.ink)
                SettingsBadge(text: "Experimental")
            }
            Text("Needs the `claude` CLI (see CLI Agents). Calls count toward your Claude Code usage and take a few seconds each. Can't generate images.")
                .font(.system(size: 12))
                .foregroundStyle(SP.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var baseURLField: some View {
        TextField("", text: Binding(
            get: { store.baseURL(for: provider) },
            set: { store.setBaseURL($0, for: provider) }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 12.5, design: .monospaced))
        .foregroundStyle(MagpieTheme.gray(0.87))
        .focused($keyFocused)
        .padding(.horizontal, 10)
        .frame(height: SettingsMetrics.control)
        .background(pillField(focused: keyFocused))
    }

    @ViewBuilder private var modelField: some View {
        let models = store.discoveredModels(for: provider)
        let current = store.selectedModel(for: provider)
        Menu {
            ForEach(models, id: \.self) { model in
                Button {
                    store.setSelectedModel(model, for: provider)
                } label: {
                    if model == current { Label(model, systemImage: "checkmark") } else { Text(model) }
                }
            }
            if !models.isEmpty {
                Divider()
                Button("Reload models") { Task { await store.refreshModels(provider) } }
            }
        } label: {
            AquaPopUpLabel(
                title: isTesting && models.isEmpty
                    ? "Loading models…"
                    : models.isEmpty
                        ? (store.isConfigured(provider) ? "Test to load models" : "Add a key first")
                        : current,
                height: SettingsMetrics.control,
                expand: true,
                isLoading: isTesting && models.isEmpty
            )
            .opacity(models.isEmpty ? 0.6 : 1)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(models.isEmpty)
    }

    @ViewBuilder private var status: some View {
        switch store.result(for: provider) {
        case .testing:
            StatusLine(text: "Testing…", tint: SP.muted, dot: Color(red: 0.95, green: 0.6, blue: 0.05))
        case .success:
            StatusLine(text: store.latency(for: provider).map { "Connected · \($0) ms" } ?? "Connected")
        case .failure(let message):
            StatusLine(text: message, tint: MagpieTheme.adaptive(light: Color(red: 0.75, green: 0.4, blue: 0.05), dark: Color(red: 1, green: 0.7, blue: 0.4)), dot: .orange)
                .help(message)
        case .idle:
            if store.isConfigured(provider) {
                StatusLine(text: provider.kind.needsKey ? "Key saved" : "Not tested yet", tint: SP.muted, dot: SP.muted)
            } else {
                StatusLine(text: "Not connected", tint: SP.muted, dot: SP.faint)
            }
        }
    }
}

// MARK: - CLI Agents (+ MCP server)

struct CLIAgentsSettingsView: View {
    let detector: CLIAgentDetector
    @AppStorage("ai.defaultCLIAgent") private var defaultAgentID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            MCPServerCard()

            SettingsSection("Agents on this Mac",
                            footer: "The default agent is pre-selected when you export a build pack.") {
                GhostPillButton(title: "Scan again", icon: "arrow.clockwise") { detector.detectAll() }
            } content: {
                ForEach(Array(CLIAgent.all.enumerated()), id: \.element.id) { index, agent in
                    if index > 0 { SettingsDivider() }
                    CLIAgentRow(
                        agent: agent,
                        status: detector.status(for: agent),
                        isDefault: defaultAgentID == agent.id,
                        onSetDefault: { defaultAgentID = (defaultAgentID == agent.id ? "" : agent.id) }
                    )
                }
            }
        }
        .onAppear { if detector.statuses.isEmpty { detector.detectAll() } }
    }
}

private struct CLIAgentRow: View {
    let agent: CLIAgent
    let status: CLIStatus
    let isDefault: Bool
    let onSetDefault: () -> Void
    @State private var copied = false

    private var isMissing: Bool { if case .notFound = status { return true }; return false }

    private var logo: String {
        switch agent.id {
        case "claude": return "claudecode"
        case "gemini": return "geminicli"
        default: return agent.id
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            BrandLogo(name: logo, size: 28)
                .opacity(isMissing ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(agent.displayName).font(.system(size: 13, weight: .medium)).foregroundStyle(SP.ink).lineLimit(1)
                    if agent.isLegacy { SettingsBadge(text: "Legacy") }
                }
                Text(subtitle).font(.system(size: 12)).foregroundStyle(SP.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
    }

    private var subtitle: String {
        switch status {
        case .installed(let version, _): return version
        case .notFound: return "Not installed"
        default: return agent.summary
        }
    }

    @ViewBuilder private var trailing: some View {
        switch status {
        case .installed:
            GhostPillButton(title: isDefault ? "Default" : "Set as default",
                            icon: isDefault ? "checkmark" : nil, action: onSetDefault)
                .help(isDefault ? "Default agent for build packs. Click to unset." : "Pre-select this agent for build packs")
        case .detecting, .unknown:
            ProgressView().controlSize(.small)
        case .notFound:
            HStack(spacing: 8) {
                if let url = URL(string: agent.docsURL) {
                    GhostPillButton(title: "Docs", icon: "arrow.up.right") { NSWorkspace.shared.open(url) }
                }
                GhostPillButton(title: copied ? "Copied" : "Copy install", icon: copied ? "checkmark" : "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(agent.installCommand, forType: .string)
                    withAnimation(MagpieTheme.uiMotion) { copied = true }
                    Task { try? await Task.sleep(nanoseconds: 1_500_000_000); withAnimation { copied = false } }
                }
                .help(agent.installCommand)
            }
        }
    }
}

/// Local MCP server: on/off, ready-to-paste config, and (on demand) port,
/// token and per-capability permissions.
private struct MCPServerCard: View {
    @AppStorage("mcpEnabled") private var enabled = false
    @AppStorage("mcpPort") private var port = 4319
    // Per-capability permissions (keys match MCPCapability.key). Default on.
    @AppStorage("mcpCap_browse") private var capBrowse = true
    @AppStorage("mcpCap_create") private var capCreate = true
    @AppStorage("mcpCap_add") private var capAdd = true
    @AppStorage("mcpCap_edit") private var capEdit = true
    @AppStorage("mcpCap_export") private var capExport = true
    @State private var copied: String?
    @State private var showAdvanced = false

    private var manager: MCPServerManager { .shared }
    private var token: String { manager.token }
    private var endpoint: String { "http://127.0.0.1:\(port)/mcp" }
    private var claudeCommand: String {
        "claude mcp add --transport http magpie \(endpoint) --header \"Authorization: Bearer \(token)\""
    }
    private var jsonConfig: String {
        """
        { "mcpServers": {
            "magpie": {
              "type": "http",
              "url": "\(endpoint)",
              "headers": { "Authorization": "Bearer \(token)" }
            }
        } }
        """
    }

    private var subtitle: String {
        guard enabled else { return "Off · agents can't reach your library" }
        return manager.isRunning ? "Running on localhost:\(port)" : "Starting…"
    }

    var body: some View {
        SettingsSection("MCP server") {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share your library with agents")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(SP.ink)
                    if enabled && manager.isRunning {
                        StatusLine(text: subtitle)
                    } else {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(SP.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GlassToggle(isOn: $enabled)
                    .accessibilityLabel("MCP server")
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, 10)
            .frame(minHeight: 54)

            if enabled {
                SettingsDivider()
                connection
                SettingsDivider()
                advancedToggle
                if showAdvanced { advanced }
            }
        }
        .animation(MagpieTheme.uiMotion, value: enabled)
        .onChange(of: enabled) { _, newValue in manager.apply(enabled: newValue) }
    }

    /// Ready-to-paste config and the copy actions.
    private var connection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let err = manager.lastError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(MagpieTheme.adaptive(light: Color(red: 0.80, green: 0.18, blue: 0.16), dark: Color(red: 1, green: 0.45, blue: 0.42)))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(highlighted(jsonConfig))
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MagpieTheme.adaptive(light: Color.black.opacity(0.04), dark: Color.black.opacity(0.28))))

            FlowLayout(spacing: 8) {
                copyButton("Copy Claude Code command", icon: "terminal", text: claudeCommand, id: "cmd")
                copyButton("Copy JSON", icon: "doc.on.doc", text: jsonConfig, id: "json")
                copyButton("Copy token", icon: "key", text: token, id: "token")
            }
        }
        .padding(SettingsMetrics.rowInset)
    }

    private func copyButton(_ title: String, icon: String, text: String, id: String) -> some View {
        GhostPillButton(title: copied == id ? "Copied" : title,
                        icon: copied == id ? "checkmark" : icon) { copy(text, id: id) }
    }

    /// The whole row opens the port and permission rows below it.
    private var advancedToggle: some View {
        Button {
            withAnimation(MagpieTheme.uiMotion) { showAdvanced.toggle() }
        } label: {
            HStack {
                Text("Port and permissions")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SP.ink)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SP.muted)
                    .rotationEffect(.degrees(showAdvanced ? 90 : 0))
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showAdvanced ? "Expanded" : "Collapsed")
    }

    private var advanced: some View {
        VStack(spacing: 0) {
            SettingsDivider()
            SettingsRow(title: "Port", subtitle: "Restarts the server when changed") {
                TextField("4319", value: $port, format: .number.grouping(.never))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(MagpieTheme.gray(0.87))
                    .multilineTextAlignment(.center)
                    .frame(width: 64, height: SettingsMetrics.control)
                    .aquaField()
                    .onChange(of: port) { _, _ in manager.restart() }
            }
            permission(.browse, $capBrowse)
            permission(.create, $capCreate)
            permission(.add, $capAdd)
            permission(.edit, $capEdit)
            permission(.export, $capExport)
        }
        .transition(.opacity)
    }

    private func permission(_ capability: MCPCapability, _ isOn: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            SettingsDivider()
            SettingsRow(title: capability.title, subtitle: capability.subtitle) {
                GlassToggle(isOn: isOn).accessibilityLabel(capability.title)
            }
        }
    }

    /// Keys light blue, string values green (design code block).
    private func highlighted(_ code: String) -> AttributedString {
        var out = AttributedString()
        var inString = false
        var current = ""
        var stringIndex = 0
        func flush(_ color: Color) {
            guard !current.isEmpty else { return }
            var part = AttributedString(current)
            part.foregroundColor = color
            out += part
            current = ""
        }
        for ch in code {
            if ch == "\"" {
                if inString {
                    current.append(ch)
                    // Alternate: a key is followed by ":", a value isn't — approximate by
                    // counting strings: odd ones on a line are keys.
                    flush(stringIndex % 2 == 0
                          ? MagpieTheme.adaptive(light: Color(red: 30/255, green: 95/255, blue: 200/255), dark: Color(red: 138/255, green: 180/255, blue: 248/255))
                          : MagpieTheme.adaptive(light: Color(red: 28/255, green: 130/255, blue: 64/255), dark: Color(red: 126/255, green: 226/255, blue: 160/255)))
                    stringIndex += 1
                    inString = false
                } else {
                    flush(MagpieTheme.gray(0.7))
                    current.append(ch)
                    inString = true
                }
            } else {
                if ch == "\n" && !inString { stringIndex = 0 }
                current.append(ch)
            }
        }
        flush(MagpieTheme.gray(0.7))
        return out
    }

    private func copy(_ text: String, id: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(MagpieTheme.uiMotion) { copied = id }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation(MagpieTheme.uiMotion) { if copied == id { copied = nil } }
        }
    }
}

// MARK: - About

struct AboutSettingsView: View {
    @AppStorage(UpdateChecker.autoKey) private var autoCheck = true
    @State private var notes = ReleaseNotes.load(version: UpdateChecker.currentVersion)
    private var updates: UpdateChecker { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                header

                if let notes {
                    SettingsSection("What's new in \(notes.version)") {
                        AboutLink(title: "All release notes", url: UpdateChecker.releasesPage)
                    } content: {
                        ForEach(notes.highlights) { item in
                            if item.id > 0 { SettingsDivider() }
                            highlight(item)
                        }
                    }
                }

                SettingsSection("Updates") {
                    SettingsRow(title: "Check automatically", subtitle: "Once a day, when Magpie opens") {
                        GlassToggle(isOn: $autoCheck)
                            .accessibilityLabel("Check for updates automatically")
                    }
                }

                HStack(spacing: 22) {
                    AboutLink(title: "GitHub", url: UpdateChecker.repository)
                    AboutLink(title: "Report a problem", url: reportURL)
                    AboutLink(title: "Acknowledgements", url: UpdateChecker.acknowledgements)
                    Spacer(minLength: 0)
                    Text("© 2026 Magpie").font(.system(size: 12)).foregroundStyle(SP.muted)
                }
                .padding(.horizontal, 2)
            }
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 26)
        }
        .scrollIndicators(.never)
    }

    private var header: some View {
        HStack(spacing: 18) {
            Image("BrandIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                .elevation(.mid)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Magpie")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(SP.ink)
                    Text(UpdateChecker.currentVersion)
                        .font(.system(size: 13))
                        .foregroundStyle(SP.muted)
                        .textSelection(.enabled)
                }
                Text("Collect references. Hand them to your agents.")
                    .font(.system(size: 13))
                    .foregroundStyle(SP.text2)
                    .fixedSize(horizontal: false, vertical: true)
                updateStatus
                    .frame(minHeight: 16)
                    .padding(.top, 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            updateButton
        }
    }

    private func highlight(_ item: ReleaseNotes.Highlight) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SP.ink)
            if !item.detail.isEmpty {
                Text(item.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(SP.muted)
                    .lineLimit(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, 9)
    }

    /// A new GitHub issue with the versions filled in; the user sees and edits it
    /// in the browser before anything is sent.
    private var reportURL: URL {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let body = "**What happened?**\n\n\n**Steps to see it**\n\n\n---\nMagpie \(UpdateChecker.currentVersion) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return UpdateChecker.repository.appending(path: "issues/new").appending(queryItems: [URLQueryItem(name: "body", value: body)])
    }

    @ViewBuilder private var updateButton: some View {
        if case .available(let version, let page) = updates.state {
            GelPillButton(title: "Download \(version)", icon: "arrow.down") { NSWorkspace.shared.open(page) }
        } else {
            GelPillButton(title: "Check for updates") { Task { await updates.check() } }
                .disabled(updates.state == .checking)
        }
    }

    @ViewBuilder private var updateStatus: some View {
        switch updates.state {
        case .checking:
            StatusLine(text: "Checking…", tint: SP.muted, dot: Color(red: 0.95, green: 0.6, blue: 0.05))
        case .upToDate:
            StatusLine(text: "You're up to date", tint: SP.muted)
        case .available:
            StatusLine(text: "A new version is ready to download", tint: SP.muted, dot: SP.storageImages)
        case .failed:
            StatusLine(text: "Couldn't reach GitHub. Try again in a moment.", tint: SP.muted, dot: .orange)
        case .idle:
            if let date = updates.lastCheck {
                Text("Last checked \(date.formatted(.relative(presentation: .named)))")
                    .font(.system(size: 12))
                    .foregroundStyle(SP.muted)
            }
        }
    }
}

/// Quiet footer link that brightens and underlines under the pointer.
private struct AboutLink: View {
    let title: String
    let url: URL
    @State private var hovering = false

    var body: some View {
        Link(destination: url) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hovering ? SP.ink : SP.text2)
                .underline(hovering)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Small glossy app-style tile holding a white glyph (settings source list).
private struct SourceListTile: View {
    let icon: String
    let color: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Image(systemName: icon)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(
                ZStack(alignment: .top) {
                    shape.fill(LinearGradient(colors: [color.opacity(0.8), color], startPoint: .top, endPoint: .bottom))
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                        .frame(height: 9)
                        .padding(.horizontal, 1.5)
                        .padding(.top, 1)
                    shape.strokeBorder(Color.black.opacity(0.22), lineWidth: 0.5)
                }
            )
    }
}
