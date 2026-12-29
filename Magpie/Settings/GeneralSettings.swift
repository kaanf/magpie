//
//  GeneralSettings.swift
//  Magpie
//
//  Settings → General: capturing, where new saves go, startup. (18.1, 18.7)
//

import SwiftUI
import AppKit
import SwiftData
import ServiceManagement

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

            NewSavesSection()

            SettingsSection("App") {
                SettingsRow(title: "Open at login", subtitle: loginError ?? "Start Cumulus when you log in") {
                    MagpieSwitch(isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                        .accessibilityLabel("Open at login")
                }
                SettingsDivider()
                SettingsRow(title: "Demo content", subtitle: "Fill the library with sample saves") {
                    SmallPill(title: "Load demo", action: onLoadDemo)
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

// MARK: - Capture

/// Screenshot shortcut: click the keys to record new ones. Writes the same
/// AppStorage keys ContentView watches to (re)register it.
struct QuickCaptureRow: View {
    @AppStorage("screenshotHotKeyEnabled") private var isEnabled = true
    @AppStorage("screenshotHotKeyCode") private var keyCode = 26
    @AppStorage("screenshotHotKeyModifiers") private var modifiers = 768
    @AppStorage("screenshotHotKeyDisplay") private var display = "⌘⇧7"

    @Environment(SettingsOverlays.self) private var overlays
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        SettingsRow(title: "Quick capture",
                    subtitle: isRecording ? "Press the new keys, or Esc to cancel" : "Grab any part of the screen") {
            HStack(spacing: 16) {
                Button {
                    isRecording ? stopRecording() : startRecording()
                } label: {
                    if isRecording {
                        Text("New shortcut")
                            .font(.system(size: 13))
                            .foregroundStyle(MagpieTheme.floatingMuted)
                            .padding(.horizontal, 12)
                            .fieldBox(focused: true)
                    } else {
                        HStack(spacing: 4) {
                            ForEach(Array(display.enumerated()), id: \.offset) { _, key in KeyCap(text: String(key).uppercased()) }
                        }
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.4)
                .help("Click, then press a new shortcut")
                .accessibilityLabel("Shortcut \(display)")

                MagpieSwitch(isOn: $isEnabled)
                    .accessibilityLabel("Quick capture")
            }
        }
        .onChange(of: isEnabled) { _, isOn in if !isOn { stopRecording() } }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        isRecording = true
        overlays.onEscape = stopRecording
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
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
        guard isRecording else { return }
        isRecording = false
        overlays.onEscape = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// The Safari extension's local bridge, and the way to Safari's own switch.
struct SafariExtensionRow: View {
    @AppStorage(BrowserExtensionBridge.enabledKey) private var isEnabled = true

    private var subtitle: String {
        if !isEnabled { return "Safari can't save to Cumulus" }
        let error = BrowserExtensionBridge.shared.lastError
        if let error, error.contains("in use") { return "Another copy of the app is open. Quit it, then turn this off and on" }
        return error ?? "Right-click any image and choose Save Image to Cumulus"
    }

    var body: some View {
        SettingsRow(title: "Save from Safari", subtitle: subtitle) {
            HStack(spacing: 16) {
                if isEnabled {
                    SmallPill(title: "Set up in Safari") { BrowserExtensionBridge.openSafariExtensionSettings() }
                }
                MagpieSwitch(isOn: Binding(get: { isEnabled }, set: { on in
                    isEnabled = on
                    BrowserExtensionBridge.shared.apply(enabled: on)
                }))
                .accessibilityLabel("Save from Safari")
            }
        }
    }
}

// MARK: - New saves

/// Where in-app saves land in the open library, and whether AI tags them.
private struct NewSavesSection: View {
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @Query(sort: \AssetCollection.name) private var allCollections: [AssetCollection]
    @AppStorage(LibraryManager.activeKey) private var activeLibraryID = ""
    @AppStorage(NewSaves.autoTagKey) private var autoTag = false
    @AppStorage(AIFeatures.autoTagKey) private var tagsAreOn = true
    @State private var targetID: String?
    @State private var providerName: String?

    private var library: Library? { libraries.first { $0.id.uuidString == activeLibraryID } ?? libraries.first }
    private var collections: [AssetCollection] { allCollections.filter { $0.libraryID == library?.id } }
    private var target: AssetCollection? { collections.first { $0.id.uuidString == targetID } }

    private var tagSubtitle: String {
        if !tagsAreOn { return "Turn on Tags in AI providers first" }
        guard let providerName else { return "Choose a default in AI providers first" }
        return "\(providerName) looks at each new picture and video and adds tags"
    }

    var body: some View {
        SettingsSection("New saves") {
            SettingsRow(title: "Save to", subtitle: "For everything you add to \(library?.name ?? "this library")") {
                PopUpMenu(title: target?.name ?? "Library only", width: 176) {
                    choice("Library only", id: nil)
                    if !collections.isEmpty { Divider() }
                    ForEach(collections) { choice($0.name, id: $0.id.uuidString) }
                }
            }
            SettingsDivider()
            SettingsRow(title: "Tag automatically", subtitle: tagSubtitle) {
                MagpieSwitch(isOn: $autoTag)
                    .disabled(!tagsAreOn || providerName == nil)
                    .accessibilityLabel("Tag new saves automatically")
            }
        }
        .onAppear {
            guard AIClient.resolveDefault() != nil else { return }
            providerName = AIProviderStore().defaultProviderID.flatMap(AIProvider.provider(id:)).map(ProviderBrand.shortName) ?? "AI"
        }
        .task(id: library?.id) {
            targetID = UserDefaults.standard.string(forKey: NewSaves.collectionKey(for: library?.id))
        }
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
