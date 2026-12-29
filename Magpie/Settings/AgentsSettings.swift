//
//  AgentsSettings.swift
//  Magpie
//
//  Settings → Agents: the MCP server, and the coding agents on this Mac.
//  (18.5, 18.7)
//

import SwiftUI
import AppKit

struct AgentsSettingsView: View {
    let detector: CLIAgentDetector
    @AppStorage("ai.defaultCLIAgent") private var defaultAgentID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            MCPServerGroup()

            SettingsSection(title: "On this Mac") {
                TextButton(title: "Scan again") { detector.detectAll() }
            } content: {
                ForEach(Array(CLIAgent.all.enumerated()), id: \.element.id) { index, agent in
                    if index > 0 { SettingsDivider() }
                    AgentRow(agent: agent, status: detector.status(for: agent), isDefault: defaultAgentID == agent.id) {
                        defaultAgentID = defaultAgentID == agent.id ? "" : agent.id
                    }
                }
            }
        }
        .onAppear { if detector.statuses.isEmpty { detector.detectAll() } }
    }
}

// MARK: - One agent

private struct AgentRow: View {
    let agent: CLIAgent
    let status: CLIStatus
    let isDefault: Bool
    let onToggleDefault: () -> Void

    private var logo: String {
        switch agent.id {
        case "claude": return "claudecode"
        case "gemini": return "geminicli"
        default: return agent.id
        }
    }

    private var subtitle: String {
        let state: String
        switch status {
        // "2.1.4 (Claude Code)" → "2.1.4"
        case .installed(let version, _): state = version.split(separator: " ").first { $0.first?.isNumber == true }.map(String.init) ?? version
        case .notFound: state = "Not installed"
        case .detecting, .unknown: return "Looking for it…"
        }
        return agent.isLegacy ? "\(state). Replaced by Antigravity." : state
    }

    var body: some View {
        HStack(spacing: 12) {
            BrandLogo(name: logo, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(agent.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ControlColor.ink)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(MagpieTheme.floatingMuted)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .frame(height: SettingsMetrics.row)
    }

    @ViewBuilder private var trailing: some View {
        switch status {
        case .installed where isDefault:
            TextButton(title: "Default for exports", action: onToggleDefault)
                .help("Chosen for you when you export a collection. Click to unset.")
        case .installed:
            SmallPill(title: "Make default", action: onToggleDefault)
                .help("Choose this agent for you when you export a collection")
        case .detecting, .unknown:
            ProgressView().controlSize(.small)
        case .notFound:
            HStack(spacing: 8) {
                if let url = URL(string: agent.docsURL) {
                    TextButton(title: "Docs") { NSWorkspace.shared.open(url) }
                }
                CopyButton(title: "Copy install command", text: agent.installCommand)
                    .help(agent.installCommand)
            }
        }
    }
}

// MARK: - MCP server

/// On or off, what to paste into an agent, and (on demand) port and permissions.
private struct MCPServerGroup: View {
    @AppStorage("mcpEnabled") private var isEnabled = false
    @AppStorage("mcpPort") private var port = 4319
    @State private var showsDetails = false
    @FocusState private var isPortFocused: Bool

    private var manager: MCPServerManager { .shared }
    private var endpoint: String { "http://127.0.0.1:\(port)/mcp" }

    private func command(token: String) -> String {
        "claude mcp add --transport http offprint \(endpoint) --header \"Authorization: Bearer \(token)\""
    }

    private var jsonConfig: String {
        """
        { "mcpServers": {
            "offprint": {
              "type": "http",
              "url": "\(endpoint)",
              "headers": { "Authorization": "Bearer \(manager.token)" }
            }
        } }
        """
    }

    var body: some View {
        SettingsGroup {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Let agents use your library")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ControlColor.ink)
                    status
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MagpieSwitch(isOn: $isEnabled)
                    .accessibilityLabel("Let agents use your library")
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .frame(height: isEnabled ? 56 : SettingsMetrics.row)

            if isEnabled {
                connection
                SettingsDivider()
                detailsButton
                if showsDetails { details }
            }
        }
        .animation(MagpieTheme.uiMotion, value: isEnabled)
        .onChange(of: isEnabled) { _, isOn in manager.apply(enabled: isOn) }
    }

    @ViewBuilder private var status: some View {
        if !isEnabled {
            StatusText(text: "Claude Code and others can search and add saves")
        } else if let error = manager.lastError {
            StatusText(text: error, tint: ControlColor.warning).help(error)
        } else if manager.isRunning {
            StatusText(text: "Running on this Mac, port " + String(port), dot: ControlColor.green)
        } else {
            StatusText(text: "Starting…")
        }
    }

    private var connection: some View {
        let shape = RoundedRectangle(cornerRadius: ControlMetrics.radius, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            // The token itself is only ever copied.
            Text(command(token: "••••••••"))
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(3)
                .foregroundStyle(ControlColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background {
                    shape.fill(ControlColor.raised)
                    shape.strokeBorder(ControlColor.line, lineWidth: 0.5)
                }
            HStack(spacing: 8) {
                CopyButton(title: "Copy for Claude Code", text: command(token: manager.token), role: .primary)
                CopyButton(title: "Copy JSON", text: jsonConfig)
                CopyButton(title: "Copy token", text: manager.token)
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.bottom, SettingsMetrics.rowInset)
    }

    private var detailsButton: some View {
        Button {
            withAnimation(MagpieTheme.uiMotion) { showsDetails.toggle() }
        } label: {
            HStack {
                Text("Port and permissions")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ControlColor.ink)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .rotationEffect(.degrees(showsDetails ? 90 : 0))
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .frame(height: SettingsMetrics.compactRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showsDetails ? "Expanded" : "Collapsed")
    }

    private var details: some View {
        VStack(spacing: 0) {
            SettingsDivider()
            SettingsRow(title: "Port", subtitle: "Changing it restarts the server", isCompact: true) {
                TextField("4319", value: $port, format: .number.grouping(.never))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(ControlColor.ink)
                    .multilineTextAlignment(.center)
                    .focused($isPortFocused)
                    .frame(width: 56)
                    .fieldBox(focused: isPortFocused)
                    .onChange(of: port) { manager.restart() }
                    .accessibilityLabel("Port")
            }
            ForEach(MCPCapability.allCases, id: \.self) { capability in
                SettingsDivider()
                PermissionRow(capability: capability)
            }
        }
        .transition(.opacity)
    }
}

private struct PermissionRow: View {
    let capability: MCPCapability
    @AppStorage private var isOn: Bool

    init(capability: MCPCapability) {
        self.capability = capability
        _isOn = AppStorage(wrappedValue: true, capability.key)
    }

    var body: some View {
        SettingsRow(title: capability.title, isCompact: true) {
            MagpieSwitch(isOn: $isOn).accessibilityLabel(capability.title)
        }
    }
}
