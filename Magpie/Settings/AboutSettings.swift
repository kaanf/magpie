//
//  AboutSettings.swift
//  Magpie
//
//  Settings → About: version, what's new, updates. (18.6, 18.7)
//

import SwiftUI
import AppKit

struct AboutSettingsView: View {
    @AppStorage(UpdateChecker.autoKey) private var checksAutomatically = true
    @State private var notes = ReleaseNotes.load(version: UpdateChecker.currentVersion, limit: 3)
    private var updates: UpdateChecker { .shared }

    var body: some View {
        VStack(spacing: 0) {
            SettingsPage {
                VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                    header.padding(.bottom, 6)
                    if let notes { whatsNew(notes) }
                    updatesSection
                }
                .padding(.top, 20)
            }
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image("BrandIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Magpie")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ControlColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Collect references. Hand them to your agents.")
                    .font(.system(size: 13))
                    .foregroundStyle(ControlColor.muted)
                status.padding(.top, 2)
            }
        }
    }

    @ViewBuilder private var status: some View {
        let version = UpdateChecker.currentVersion
        switch updates.state {
        case .checking: StatusText(text: "Checking…")
        case .upToDate: StatusText(text: "\(version) is the latest version", dot: ControlColor.green)
        case .available(let new, _): StatusText(text: "\(new) is ready to download", dot: ControlColor.blue)
        case .failed: StatusText(text: "Couldn't reach GitHub. Try again in a moment.", tint: ControlColor.warning)
        case .idle: StatusText(text: "Version \(version)")
        }
    }

    private func whatsNew(_ notes: ReleaseNotes) -> some View {
        SettingsSection(title: "New in \(notes.version)") {
            TextButton(title: "All release notes") { NSWorkspace.shared.open(UpdateChecker.releasesPage) }
        } content: {
            ForEach(notes.highlights) { item in
                if item.id > 0 { SettingsDivider() }
                SettingsRow(title: item.title, subtitle: item.detail) { EmptyView() }
            }
        }
    }

    private var updatesSection: some View {
        SettingsSection("Updates") {
            if case .available(let version, let page) = updates.state {
                SettingsRow(title: "Magpie \(version)", subtitle: "You have \(UpdateChecker.currentVersion)") {
                    SmallPill(title: "Download", role: .primary) { NSWorkspace.shared.open(page) }
                }
                SettingsDivider()
            }
            SettingsRow(title: "Check automatically", subtitle: "Once a day, when Magpie opens") {
                HStack(spacing: 16) {
                    SmallPill(title: "Check now") { Task { await updates.check() } }
                        .disabled(updates.state == .checking)
                    MagpieSwitch(isOn: $checksAutomatically)
                        .accessibilityLabel("Check for updates automatically")
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 24) {
            AboutLink(title: "GitHub", url: UpdateChecker.repository)
            AboutLink(title: "Report a problem", url: reportURL)
            AboutLink(title: "Acknowledgements", url: UpdateChecker.acknowledgements)
            Spacer(minLength: 0)
            Text("© 2026 Magpie")
                .font(.system(size: 13))
                .foregroundStyle(ControlColor.muted)
        }
        .padding(.horizontal, SettingsMetrics.pageInset + 2)
        .padding(.top, 12)
        .padding(.bottom, 18)
    }

    /// A new GitHub issue with the versions filled in; the user sees and edits it
    /// in the browser before anything is sent.
    private var reportURL: URL {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let body = "**What happened?**\n\n\n**Steps to see it**\n\n\n---\nMagpie \(UpdateChecker.currentVersion) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return UpdateChecker.repository.appending(path: "issues/new").appending(queryItems: [URLQueryItem(name: "body", value: body)])
    }
}

private struct AboutLink: View {
    let title: String
    let url: URL
    @State private var isHovered = false

    var body: some View {
        Link(destination: url) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ControlColor.ink)
                .underline(isHovered)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
