//
//  SettingsView.swift
//  Magpie
//
//  The centered modal settings window (opened by the gear icon). A dark glass
//  card with a sidebar of tabs — General, Libraries, AI Providers, CLI Agents
//  (which also hosts the MCP server), About. The dimmed backdrop and
//  click-outside-to-close are provided by the caller (GalleryGridView). Esc
//  also closes it. The card is always dark, whatever the app theme (design).
//

import SwiftUI
import AppKit
import SwiftData
import ServiceManagement
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, libraries, providers, cli, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:   return "General"
        case .libraries: return "Libraries"
        case .providers: return "AI Providers"
        case .cli:       return "CLI Agents"
        case .about:     return "About"
        }
    }

    var subtitle: String {
        switch self {
        case .general:   return "How Magpie looks and behaves on your Mac."
        case .libraries: return "Each library keeps its own saves and collections. Switch between them from the toolbar."
        case .providers: return "Bring your own key. Keys stay in the macOS Keychain, never on disk."
        case .cli:       return "Let coding agents read your library through MCP."
        case .about:     return ""
        }
    }

    /// Fill of the glossy source-list tile.
    var tileColor: Color {
        switch self {
        case .general:   return Color(red: 0.52, green: 0.52, blue: 0.56)
        case .libraries: return Color(red: 0.96, green: 0.55, blue: 0.13)
        case .providers: return Color(red: 0.62, green: 0.35, blue: 0.96)
        case .cli:       return Color(red: 0.2, green: 0.2, blue: 0.23)
        case .about:     return Color(red: 0.3, green: 0.68, blue: 0.24)
        }
    }

    var icon: String {
        switch self {
        case .general:   return "gearshape"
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
    static let muted = MagpieTheme.adaptive(light: Color(red: 120/255, green: 120/255, blue: 126/255),
                                            dark: Color(red: 125/255, green: 125/255, blue: 130/255))
    static let faint = MagpieTheme.adaptive(light: Color(red: 160/255, green: 160/255, blue: 166/255),
                                            dark: Color(red: 95/255, green: 95/255, blue: 101/255))
    static let fill = MagpieTheme.fg(0.07)
    static let stroke = MagpieTheme.fg(0.08)
    static let card = MagpieTheme.adaptive(light: Color.white.opacity(0.7), dark: Color.white.opacity(0.04))
    static let green = Color(red: 52/255, green: 199/255, blue: 89/255)
    static let greenText = MagpieTheme.adaptive(light: Color(red: 28/255, green: 130/255, blue: 64/255),
                                                dark: Color(red: 126/255, green: 226/255, blue: 160/255))
    static let blue = MagpieTheme.adaptive(light: Color(red: 40/255, green: 110/255, blue: 220/255),
                                           dark: Color(red: 162/255, green: 199/255, blue: 255/255))
}

struct SettingsSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.66)
            .textCase(.uppercase)
            .foregroundStyle(SP.muted)
            .padding(.leading, 2)
    }
}

/// Rounded group that holds rows separated by hairlines.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(AquaGroupBox())
    }
}

struct SettingsDivider: View {
    var body: some View { EtchedDivider().padding(.horizontal, 14) }
}

/// Icon circle + title/subtitle + trailing control.
struct SettingsRow<Trailing: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MagpieTheme.adaptive(light: Color(white: 0.25), dark: Color(red: 207/255, green: 207/255, blue: 212/255)))
                .frame(width: 30, height: 30)
                .background(Circle().fill(SP.fill))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(SP.ink)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(SP.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Aqua switch: when on, the track is the same blue Aqua gel as the app's
/// primary buttons (`AquaGel`); when off, a recessed grey groove. The knob is a
/// glossy white pearl. Used everywhere a switch appears — directly as
/// `GlassToggle`, or through `.toggleStyle(.aqua)` for a labelled `Toggle`.
struct GlassToggle: View {
    @Binding var isOn: Bool
    var compact = false

    @Environment(\.colorScheme) private var scheme

    private var width: CGFloat { compact ? 32 : 40 }
    private var height: CGFloat { compact ? 19 : 24 }
    private var knob: CGFloat { height - 4 }

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                offTrack
                    .opacity(isOn ? 0 : 1)
                AquaGel(shape: Capsule())
                    .opacity(isOn ? 1 : 0)
                pearl
                    .frame(width: knob, height: knob)
                    .padding(2)
            }
            .frame(width: width, height: height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }

    /// The groove the knob sits in when off: slightly darker at the top, as if
    /// pressed into the surface.
    private var offTrack: some View {
        let dark = scheme == .dark
        return Capsule()
            .fill(LinearGradient(
                colors: dark
                    ? [Color.white.opacity(0.10), Color.white.opacity(0.16)]
                    : [Color(white: 0.80), Color(white: 0.89)],
                startPoint: .top, endPoint: .bottom))
            .overlay(
                Capsule().strokeBorder(
                    LinearGradient(colors: [Color.black.opacity(dark ? 0.45 : 0.22), Color.black.opacity(0.04)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
                .blur(radius: 0.6)
                .clipShape(Capsule())
            )
    }

    /// Glossy white knob: bright top, soft grey base, a thin rim and a drop shadow.
    private var pearl: some View {
        Circle()
            .fill(LinearGradient(colors: [.white, Color(white: 0.86)], startPoint: .top, endPoint: .bottom))
            .overlay(
                Ellipse()
                    .fill(LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: knob * 0.62, height: knob * 0.42)
                    .offset(y: -knob * 0.2)
            )
            .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.32), radius: 1.5, y: 1)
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

/// Pill segmented control.
struct GlassSegmented<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value?
    var body: some View {
        AquaSegmented(
            labels: options.map(\.0),
            selectedIndex: options.firstIndex { $0.1 == selection },
            height: 26
        ) { i in
            withAnimation(MagpieTheme.uiMotion) { selection = options[i].1 }
        }
    }
}

struct GhostPillButton: View {
    let title: String
    var height: CGFloat = 36
    var icon: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(.system(size: height < 34 ? 12.5 : 13, weight: .semibold))
            }
            .aquaSecondaryInk()
            .padding(.horizontal, height < 34 ? 13 : 15)
            .frame(height: height)
            .background(AquaSecondaryCapsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
    }
}

struct GelPillButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(MagpieTheme.accentGlassInk)
            .aquaInk()
            .padding(.horizontal, 18)
            .frame(height: 36)
            .background(AccentGlassCapsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
    }
}

struct StatusPill: View {
    let text: String
    var tint: Color = SP.greenText
    var dot: Color = SP.green
    var fill: Color = SP.green.opacity(0.12)
    var body: some View {
        // Glossy LED + label on a quiet lens capsule (`fill` kept for callers).
        HStack(spacing: 7) {
            AquaLED(color: dot, size: 10)
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint).lineLimit(1)
        }
        .padding(.leading, 8).padding(.trailing, 11)
        .frame(height: 26)
        .background(
            Capsule()
                .fill(MagpieTheme.adaptive(light: Color(white: 0.97), dark: Color.white.opacity(0.06)))
                .overlay(Capsule().strokeBorder(MagpieTheme.fg(0.14), lineWidth: 0.5))
        )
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
        // Golden Gate window: a real title bar with gumdrop controls, an
        // edge-to-edge source list, calm opaque surfaces and a 16 pt corner.
        VStack(spacing: 0) {
            titleBar
            HStack(spacing: 0) {
                sidebar
                Rectangle().fill(MagpieTheme.fg(0.14)).frame(width: 0.5)
                content
            }
        }
        .frame(width: 900, height: 600)
        .background(MagpieTheme.adaptive(light: Color(white: 0.98), dark: Color(red: 30/255, green: 30/255, blue: 33/255)))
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

    /// Discrete title bar: traffic lights (close is live) + the page title.
    private var titleBar: some View {
        ZStack {
            Text(tab.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SP.text2)
            HStack {
                AquaTrafficLights(onClose: onDismiss)
                    .fixedSize()
                Spacer()
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 42)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                colors: [
                    MagpieTheme.adaptive(light: Color(white: 0.995), dark: Color(white: 0.2)),
                    MagpieTheme.adaptive(light: Color(white: 0.94), dark: Color(white: 0.155)),
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
        .overlay(alignment: .bottom) {
            Rectangle().fill(MagpieTheme.fg(0.16)).frame(height: 0.5)
        }
    }

    /// Edge-to-edge source list; the selected row is the classic Aqua blue bar
    /// (the one place besides menus where selection is blue).
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(SettingsTab.allCases) { item in
                tabButton(item)
            }
            Spacer()
            HStack(spacing: 8) {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text("Magpie \(shortVersion)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SP.faint)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 12)
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .background(MagpieTheme.adaptive(light: Color(red: 0.933, green: 0.937, blue: 0.945), dark: Color(white: 0.16)))
    }

    private func tabButton(_ item: SettingsTab) -> some View {
        let on = tab == item
        return Button {
            tab = item
        } label: {
            HStack(spacing: 10) {
                SourceListTile(icon: item.icon, color: item.tileColor)
                Text(item.title)
                    .font(.system(size: 13, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Color.white : SP.ink)
                    .shadow(color: on ? MagpieTheme.aquaNavy.opacity(0.4) : .clear, radius: 0, y: -0.5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background { if on { AquaHighlightBar(shape: Rectangle()) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    private var content: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if tab != .about {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tab.title)
                                .font(.system(size: 20, weight: .bold))
                                .tracking(-0.2)
                                .foregroundStyle(SP.ink)
                            Text(tab.subtitle)
                                .font(.system(size: 13))
                                .foregroundStyle(SP.muted)
                        }
                    }

                    switch tab {
                    case .general:
                        GeneralSettingsView(onLoadDemo: onLoadDemo)
                    case .libraries:
                        LibrariesSettingsView()
                    case .providers:
                        AIProvidersSettingsView(store: store)
                    case .cli:
                        CLIAgentsSettingsView(detector: detector)
                    case .about:
                        AboutSettingsView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
            }
            .scrollIndicators(.never)
        }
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
        SettingsRow(icon: "safari", title: "Save from Safari", subtitle: subtitle) {
            HStack(spacing: 10) {
                GhostPillButton(title: "Enable in Safari…", height: 32) {
                    BrowserExtensionBridge.openSafariExtensionSettings()
                }
                GlassToggle(isOn: Binding(get: { enabled }, set: { on in
                    enabled = on
                    BrowserExtensionBridge.shared.apply(enabled: on)
                }))
            }
        }
    }
}

struct GeneralSettingsView: View {
    let onLoadDemo: () -> Void

    @AppStorage(GridDensity.key) private var gridColumns: Double = 4
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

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

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel("Appearance")
                SettingsGroup {
                    SettingsRow(icon: "moon", title: "Theme", subtitle: "Follows your Mac unless you pick one") {
                        GlassSegmented(options: [("System", "system"), ("Light", "light"), ("Dark", "dark")], selection: themeSelection)
                    }
                    SettingsDivider()
                    SettingsRow(icon: "square.grid.2x2", title: "Grid density", subtitle: "How many columns the library shows") {
                        GlassSegmented(options: GridDensity.options, selection: densitySelection)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel("Behavior")
                SettingsGroup {
                    SettingsRow(icon: "power", title: "Open at login",
                                subtitle: loginError ?? "Start Magpie when you log in") {
                        GlassToggle(isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                    }
                    SettingsDivider()
                    QuickCaptureRow()
                    SettingsDivider()
                    SettingsRow(icon: "sparkles", title: "Demo content", subtitle: "Fill the library with sample saves") {
                        GhostPillButton(title: "Load", height: 32, action: onLoadDemo)
                    }
                    // Clearing the cache lives in Libraries → storage card, next
                    // to the sizes it frees.
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel("Safari Extension")
                SettingsGroup {
                    SafariExtensionRow()
                }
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
        SettingsRow(icon: "viewfinder", title: "Quick capture",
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
            }
        }
        .onDisappear { stopRecording() }
    }

    private func keycap(_ label: String) -> some View {
        Text(label.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isRecording ? SP.blue : MagpieTheme.gray(0.87))
            .frame(minWidth: 26, minHeight: 26)
            .padding(.horizontal, label.count > 1 ? 7 : 0)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(MagpieTheme.fg(0.08)))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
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

// MARK: - Libraries

/// Full library management: list every library, switch, export any to a ZIP,
/// rename, delete, create new, import. Self-contained — reads/writes SwiftData
/// directly and changes the active library via the shared AppStorage key.
struct LibrariesSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @AppStorage("activeLibraryID") private var activeLibraryIDString = ""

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
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel("Your libraries")
                let counts = itemCounts()
                SettingsGroup {
                    ForEach(Array(libraries.enumerated()), id: \.element.id) { index, library in
                        if index > 0 { SettingsDivider() }
                        libraryRow(library, count: counts[library.id] ?? 0)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel("\(activeLibrary?.name ?? "Library") storage")
                storageCard
            }

            HStack(spacing: 8) {
                Spacer()
                GhostPillButton(title: "Import .zip…", action: importLibrary)
                GelPillButton(title: "New library", action: createLibrary)
            }
            .padding(.top, 6)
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
        let isActive = library.id == activeID
        return HStack(spacing: 12) {
            avatar(for: library, isActive: isActive)

            VStack(alignment: .leading, spacing: 3) {
                if renamingID == library.id {
                    TextField("Library name", text: $renameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SP.ink)
                        .focused($renameFocused)
                        .onSubmit { commitRename(library) }
                        .onExitCommand { renamingID = nil }
                        .padding(.horizontal, 7)
                        .frame(height: 26)
                        .aquaField(focused: renameFocused)
                } else {
                    HStack(spacing: 8) {
                        Text(library.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(SP.ink)
                        if isActive {
                            Text("Open")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SP.greenText)
                                .padding(.horizontal, 8)
                                .frame(height: 20)
                                .background(Capsule().fill(SP.green.opacity(0.14)))
                        }
                    }
                }
                Text("Created \(library.dateCreated.formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 12))
                    .foregroundStyle(SP.muted)
            }

            Spacer(minLength: 8)

            Text("\(count) \(count == 1 ? "save" : "saves")")
                .font(.system(size: 12.5))
                .foregroundStyle(MagpieTheme.gray(0.6))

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
                    .foregroundStyle(MagpieTheme.gray(0.6))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if !isActive { switchTo(library) } }
        .help(isActive ? "" : "Double-click to open")
    }

    @ViewBuilder private func avatar(for library: Library, isActive: Bool) -> some View {
        if isActive {
            Image("BrandIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .clipShape(Circle())
        } else {
            let palettes: [(Color, Color)] = [
                (Color(red: 91/255, green: 140/255, blue: 1), Color(red: 143/255, green: 107/255, blue: 1)),
                (Color(red: 246/255, green: 163/255, blue: 91/255), Color(red: 227/255, green: 93/255, blue: 155/255)),
                (Color(red: 52/255, green: 199/255, blue: 140/255), Color(red: 40/255, green: 140/255, blue: 200/255)),
            ]
            let p = palettes[abs(library.name.hashValue) % palettes.count]
            Text(String(library.name.prefix(1)).uppercased())
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(LinearGradient(colors: [p.0, p.1], startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(storage.map { ByteCountFormatter.string(fromByteCount: $0.total, countStyle: .file) } ?? "…")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(SP.ink)
                Text("on this Mac").font(.system(size: 12.5)).foregroundStyle(SP.muted)
                Spacer()
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([FileManagerHelper.assetsDirectory])
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.gray(0.6))
            }
            .padding(.bottom, 12)

            GeometryReader { geo in
                let s = storage ?? LibraryStorage(images: 0, videos: 0, thumbnails: 0, webCache: 0)
                let total = max(Double(s.total), 1)
                HStack(spacing: 2) {
                    segment(s.images, total, geo.size.width, SP.blue)
                    segment(s.videos, total, geo.size.width, Color(red: 143/255, green: 107/255, blue: 1))
                    segment(s.thumbnails, total, geo.size.width, Color(red: 246/255, green: 163/255, blue: 91/255))
                    segment(s.webCache, total, geo.size.width, Color(white: 0.45))
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 6)
            .background(Capsule().fill(MagpieTheme.fg(0.08)))
            .clipShape(Capsule())

            HStack(spacing: 16) {
                legend("Images", storage?.images, SP.blue)
                legend("Videos", storage?.videos, Color(red: 143/255, green: 107/255, blue: 1))
                legend("Thumbnails", storage?.thumbnails, Color(red: 246/255, green: 163/255, blue: 91/255))
                legend("Web cache", storage?.webCache, Color(white: 0.45))
            }
            .padding(.top, 12)

            SettingsDivider()
                .padding(.vertical, 14)

            // Cache: the two rebuildable segments above, cleared in one go.
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(cacheTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SP.ink)
                    Text(cacheCleared ? "Cleared. Rebuilds as you browse."
                                      : "Thumbnails and web pages. Your files stay.")
                        .font(.system(size: 12))
                        .foregroundStyle(SP.muted)
                }
                Spacer()
                GhostPillButton(title: isClearingCache ? "Clearing…" : "Clear cache", height: 32) {
                    clearCache()
                }
                .disabled(isClearingCache || cacheBytes == 0)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(SP.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(SP.stroke, lineWidth: 0.5))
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
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(label) \(bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")")
                .font(.system(size: 12))
                .foregroundStyle(MagpieTheme.gray(0.6))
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
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel("Provider")
                FlowLayout(spacing: 8) {
                    ForEach(providers) { provider in
                        ProviderPill(
                            provider: provider,
                            isSelected: provider.id == selected?.id,
                            isConnected: isConnected(provider)
                        ) {
                            withAnimation(MagpieTheme.uiMotion) { selectedID = provider.id }
                            Task { await store.refreshModelsIfNeeded(provider) }
                        }
                    }
                }
            }

            if let provider = selected {
                ProviderDetailCard(provider: provider, store: store)
                    .id(provider.id)
            }

            VStack(alignment: .leading, spacing: 9) {
                SettingsSectionLabel(defaultName.map { "Use \($0) for" } ?? "AI features")
                SettingsGroup {
                    SettingsRow(icon: "wand.and.sparkles", title: "Generate variation", subtitle: "New takes on any image") {
                        GlassToggle(isOn: $variationOn)
                    }
                    SettingsDivider()
                    SettingsRow(icon: "tag", title: "Vision auto-tag", subtitle: "Tags from what's in the picture") {
                        GlassToggle(isOn: $autoTagOn)
                    }
                    SettingsDivider()
                    SettingsRow(icon: "pencil", title: "Sharpen brief", subtitle: "Polish the export goal") {
                        GlassToggle(isOn: $briefOn)
                    }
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

/// Colours and short labels for the provider pills.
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

    static func letter(_ p: AIProvider) -> String {
        switch p.id {
        case "xai": return "x"
        case "ollama": return "L"
        case "openrouter": return "R"
        case "claudecode": return ">_"
        default: return String(p.displayName.prefix(1)).uppercased()
        }
    }

    /// (background, letter) colours.
    static func colors(_ p: AIProvider) -> (Color, Color) {
        func rgb(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        switch p.id {
        case "anthropic": return (rgb(0xD97757), .white)
        case "claudecode": return (rgb(0x1F1E1D), rgb(0xD97757))
        case "openai", "xai": return (rgb(0xF2F2F4), rgb(0x111111))
        case "gemini": return (rgb(0x4285F4), .white)
        case "openrouter": return (rgb(0x6D28D9), .white)
        case "deepseek": return (rgb(0x4D6BFE), .white)
        case "mistral": return (rgb(0xF97316), .white)
        default: return (rgb(0x4A4A50), .white)
        }
    }
}

private struct ProviderPill: View {
    let provider: AIProvider
    let isSelected: Bool
    let isConnected: Bool
    let action: () -> Void

    var body: some View {
        let (bg, fg) = ProviderBrand.colors(provider)
        Button(action: action) {
            HStack(spacing: 8) {
                Text(ProviderBrand.letter(provider))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(fg)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(bg))
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
                Text(ProviderBrand.shortName(provider))
                    .font(.system(size: 13, weight: .semibold))
                    .aquaSecondaryInk()
                if provider.kind == .claudeCode {
                    Text("subscription").font(.system(size: 11, weight: .medium)).foregroundStyle(MagpieTheme.gray(0.43))
                } else if provider.id == "ollama" {
                    Text("local").font(.system(size: 11, weight: .medium)).foregroundStyle(MagpieTheme.gray(0.43))
                }
                if isConnected {
                    AquaLED(color: Color(red: 0.2, green: 0.68, blue: 0.2), size: 8).padding(.leading, 2)
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, 13)
            .frame(height: 32)
            .background {
                // Selected provider sinks in (grey), never blue.
                if isSelected { AquaPressed(shape: Capsule()) } else { AquaSecondary(shape: Capsule()) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(isConnected ? "\(provider.displayName) · connected" : provider.displayName)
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
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    if provider.kind == .claudeCode { claudeCodeInfo }
                    else if provider.kind.needsKey { keyField } else { baseURLField }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 9) {
                    SettingsSectionLabel("Model")
                    modelField
                }
                .frame(width: 238)
            }

            HStack(spacing: 8) {
                statusPill
                Spacer(minLength: 8)
                GhostPillButton(title: "Test connection") { Task { await store.test(provider) } }
                    .disabled(!store.isConfigured(provider) || isTesting)
                    .opacity(store.isConfigured(provider) ? 1 : 0.45)
                GelPillButton(title: isDefault ? "Default" : "Set as default", icon: isDefault ? "checkmark" : nil) {
                    store.defaultProviderID = isDefault ? nil : provider.id
                }
                .disabled(!store.isConfigured(provider))
                .opacity(store.isConfigured(provider) ? 1 : 0.45)
                .help(isDefault ? "This provider powers AI features. Click to unset." : "Use this provider for AI features")
            }
        }
        .padding(18)
        .background(AquaGroupBox())
        .onAppear { editingKey = !store.hasKey(provider) }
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
        HStack {
            SettingsSectionLabel("API key")
            Spacer()
            Group {
                if store.hasKey(provider) && !editingKey {
                    Button("Remove") { store.setAPIKey("", for: provider); editingKey = true }
                        .foregroundStyle(MagpieTheme.adaptive(light: Color(red: 0.80, green: 0.18, blue: 0.16), dark: Color(red: 1, green: 0.45, blue: 0.42)))
                } else if store.hasKey(provider) {
                    Button("Cancel") { editingKey = false; keyDraft = "" }
                        .foregroundStyle(SP.muted)
                } else {
                    Link("Get a key ↗", destination: URL(string: provider.docsURL)!)
                        .foregroundStyle(SP.blue)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
        }

        HStack(spacing: 8) {
            if store.hasKey(provider) && !editingKey {
                Text(showKey ? store.apiKey(for: provider) : maskedKey)
                    .font(.system(size: 12.5, design: .monospaced))
                    .tracking(0.5)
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
                        Text(keyPlaceholder).font(.system(size: 13.5)).foregroundStyle(SP.muted).allowsHitTesting(false)
                    }
                }
                .onSubmit(saveKey)

                if !keyDraft.isEmpty {
                    Button(action: saveKey) {
                        Text("Save")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(MagpieTheme.accentGlassInk)
                            .aquaInk()
                            .padding(.horizontal, 11)
                            .frame(height: 21)
                            .background(AquaGel(shape: Capsule()))
                    }
                    .buttonStyle(.microAnimated)
                }
            }

            Button { showKey.toggle() } label: {
                Image(systemName: showKey ? "eye.slash" : "eye")
                    .font(.system(size: 13))
                    .foregroundStyle(SP.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showKey ? "Hide key" : "Show key")
        }
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .frame(height: 32)
        .background(pillField(focused: keyFocused))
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
        HStack {
            SettingsSectionLabel("Sign-in")
            Spacer()
            Text("Experimental")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(SP.muted)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(MagpieTheme.fg(0.06)))
        }
        Text("Uses the Claude Pro/Max account you're signed in to in Claude Code — no API key. " +
             "Needs the `claude` CLI installed (Settings → CLI Agents). Calls count toward your " +
             "Claude Code usage and take a few seconds each. Can't generate images.")
            .font(.system(size: 12))
            .foregroundStyle(SP.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var baseURLField: some View {
        SettingsSectionLabel("Server URL")
        TextField("", text: Binding(
            get: { store.baseURL(for: provider) },
            set: { store.setBaseURL($0, for: provider) }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 12.5, design: .monospaced))
        .foregroundStyle(MagpieTheme.gray(0.87))
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(pillField())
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
                height: 30,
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

    @ViewBuilder private var statusPill: some View {
        switch store.result(for: provider) {
        case .testing:
            StatusPill(text: "Testing…", tint: SP.text2, dot: Color(red: 0.95, green: 0.6, blue: 0.05), fill: MagpieTheme.fg(0.06))
        case .success:
            StatusPill(text: store.latency(for: provider).map { "Connected · \($0) ms" } ?? "Connected")
        case .failure(let message):
            StatusPill(text: message, tint: MagpieTheme.adaptive(light: Color(red: 0.75, green: 0.4, blue: 0.05), dark: Color(red: 1, green: 0.7, blue: 0.4)), dot: .orange, fill: Color.orange.opacity(0.14))
                .help(message)
                .frame(maxWidth: 260, alignment: .leading)
        case .idle:
            if store.isConfigured(provider), !store.discoveredModels(for: provider).isEmpty {
                StatusPill(text: provider.kind.needsKey ? "Key saved" : "Ready", tint: SP.text2, dot: SP.muted, fill: MagpieTheme.fg(0.06))
            }
        }
    }
}

// MARK: - CLI Agents (+ MCP server)

struct CLIAgentsSettingsView: View {
    let detector: CLIAgentDetector
    @AppStorage("ai.defaultCLIAgent") private var defaultAgentID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            MCPServerCard()

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    SettingsSectionLabel("Found on this Mac")
                    Spacer()
                    Button { detector.detectAll() } label: {
                        Label("Re-scan", systemImage: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SP.muted)
                }
                SettingsGroup {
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
                Text("The default agent is pre-selected when you export a build pack.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SP.faint)
                    .padding(.leading, 2)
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

    private var avatarColors: (Color, Color) {
        switch agent.id {
        case "claude": return (Color(red: 217/255, green: 119/255, blue: 87/255), .white)
        case "codex": return (Color(red: 242/255, green: 242/255, blue: 244/255), Color(white: 0.07))
        case "gemini", "antigravity": return (Color(red: 66/255, green: 133/255, blue: 244/255), .white)
        default: return (Color(red: 47/255, green: 47/255, blue: 52/255), .white)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(String(agent.displayName.prefix(1)))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(avatarColors.1)
                .frame(width: 30, height: 30)
                .background(Circle().fill(avatarColors.0))
                .overlay(Circle().strokeBorder(agent.id == "codex" ? MagpieTheme.fg(0.10) : Color.white.opacity(0.2), lineWidth: agent.id == "claude" ? 0 : 0.5))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(agent.displayName).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(SP.ink)
                    if agent.isLegacy {
                        Text("Legacy").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(SP.muted)
                            .padding(.horizontal, 6).frame(height: 18)
                            .background(Capsule().fill(MagpieTheme.fg(0.06)))
                    }
                }
                Text(subtitle).font(.system(size: 12)).foregroundStyle(SP.muted).lineLimit(1)
            }
            .opacity(isMissing ? 0.55 : 1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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
            if isDefault {
                Button(action: onSetDefault) { StatusPill(text: "Default") }
                    .buttonStyle(.plain)
                    .help("Default agent for build packs. Click to unset.")
            } else {
                GhostPillButton(title: "Set as default", height: 32, action: onSetDefault)
            }
        case .detecting, .unknown:
            ProgressView().controlSize(.small)
        case .notFound:
            HStack(spacing: 10) {
                Link("Docs", destination: URL(string: agent.docsURL)!)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SP.muted)
                GhostPillButton(title: copied ? "Copied" : "Copy install", height: 32, icon: copied ? "checkmark" : "doc.on.doc") {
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "server.rack")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MagpieTheme.adaptive(light: Color(white: 0.25), dark: Color(red: 207/255, green: 207/255, blue: 212/255)))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(SP.fill))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Magpie MCP server").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(SP.ink)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(SP.muted)
                }
                Spacer()
                if enabled && manager.isRunning { StatusPill(text: "Running") }
                GlassToggle(isOn: $enabled)
            }

            if enabled {
                if let err = manager.lastError {
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MagpieTheme.adaptive(light: Color(red: 0.80, green: 0.18, blue: 0.16), dark: Color(red: 1, green: 0.45, blue: 0.42)))
                        .fixedSize(horizontal: false, vertical: true)
                }

                ZStack(alignment: .topTrailing) {
                    Text(highlighted(jsonConfig))
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .padding(.trailing, 60)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MagpieTheme.adaptive(light: Color.black.opacity(0.05), dark: Color.black.opacity(0.28))))
                    GhostPillButton(title: copied == "json" ? "Copied" : "Copy", height: 26, icon: copied == "json" ? "checkmark" : "doc.on.doc") {
                        copy(jsonConfig, id: "json")
                    }
                    .padding(8)
                }

                HStack(spacing: 8) {
                    GhostPillButton(title: copied == "cmd" ? "Copied" : "Copy Claude Code command", height: 32,
                                    icon: copied == "cmd" ? "checkmark" : "terminal") { copy(claudeCommand, id: "cmd") }
                    GhostPillButton(title: copied == "token" ? "Copied" : "Copy token", height: 32,
                                    icon: copied == "token" ? "checkmark" : "key") { copy(token, id: "token") }
                    Spacer()
                    Button {
                        withAnimation(MagpieTheme.uiMotion) { showAdvanced.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Port & permissions")
                            Image(systemName: "chevron.down").rotationEffect(.degrees(showAdvanced ? 180 : 0))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SP.muted)
                    }
                    .buttonStyle(.plain)
                }

                if showAdvanced {
                    VStack(spacing: 0) {
                        SettingsRow(icon: "number", title: "Port", subtitle: "Restarts the server when changed") {
                            TextField("4319", value: $port, format: .number.grouping(.never))
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.gray(0.87))
                                .multilineTextAlignment(.center)
                                .frame(width: 64, height: 26)
                                .aquaField()
                                .onChange(of: port) { _, _ in manager.restart() }
                        }
                        permission(.browse, $capBrowse)
                        permission(.create, $capCreate)
                        permission(.add, $capAdd)
                        permission(.edit, $capEdit)
                        permission(.export, $capExport)
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(MagpieTheme.adaptive(light: Color.black.opacity(0.035), dark: Color.black.opacity(0.18))))
                    .transition(.opacity)
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(SP.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(SP.stroke, lineWidth: 0.5))
        .animation(MagpieTheme.uiMotion, value: enabled)
        .onChange(of: enabled) { _, newValue in manager.apply(enabled: newValue) }
    }

    private func permission(_ capability: MCPCapability, _ isOn: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            SettingsDivider()
            SettingsRow(icon: "checkmark.shield", title: capability.title, subtitle: capability.subtitle) {
                GlassToggle(isOn: isOn)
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
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "Version \(v) (\(b))"
    }

    var body: some View {
        VStack(spacing: 0) {
            Image("BrandIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .elevation(.mid)
                .padding(.top, 18)
            Text("Magpie")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(SP.ink)
                .padding(.top, 18)
            Text(version)
                .font(.system(size: 13))
                .foregroundStyle(SP.muted)
                .padding(.top, 4)
            Text("Collect references. Hand them to your agents.")
                .font(.system(size: 14))
                .foregroundStyle(MagpieTheme.gray(0.85))
                .padding(.top, 18)
            Spacer(minLength: 150)
            Text("© 2026 Magpie")
                .font(.system(size: 11.5))
                .foregroundStyle(SP.faint)
        }
        .frame(maxWidth: .infinity, minHeight: 548)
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
