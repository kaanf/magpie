//
//  ExportSheet.swift
//  Magpie
//
//  Export a collection as a build pack: what should be built from it, what goes
//  along and where to; then, in the same place, the finished folder and the
//  command that starts the work. A panel on the bottom menu, with the buttons in
//  the menu (MenuDialog.swift).
//  (Design: Cape → "Settings and dialogs, Golden Gate" → C2)
//

import SwiftUI
import AppKit

/// One export, from the empty form to the finished folder.
@Observable
final class ExportSession {
    let target: ExportTarget
    let collectionName: String
    let assets: [AssetItem]
    /// Empty when the collection has none.
    let designLanguage: String

    var goal = ""
    /// Before "Improve" rewrote it.
    var previousGoal: String?
    private(set) var improving: Task<Void, Never>?
    var includesDesign = true
    var gitInit = false
    private(set) var errorText: String?
    private(set) var result: ContextPackExporter.Result?
    private(set) var folder: URL

    init(target: ExportTarget, collectionName: String, assets: [AssetItem], designLanguage: String) {
        self.target = target
        self.collectionName = collectionName
        self.assets = assets
        self.designLanguage = designLanguage
        let path = UserDefaults.standard.string(forKey: ExportFolder.key) ?? ""
        folder = path.isEmpty ? ExportFolder.initial : URL(fileURLWithPath: path, isDirectory: true)
    }

    var sendsDesign: Bool { includesDesign && !designLanguage.isEmpty }

    // MARK: Actions

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            UserDefaults.standard.set(url.path, forKey: ExportFolder.key)
        }
    }

    func export() {
        stopImproving()
        do {
            let result = try ContextPackExporter.export(
                projectName: collectionName, assets: assets, target: target,
                goal: goal.trimmingCharacters(in: .whitespacesAndNewlines),
                designLanguage: sendsDesign ? designLanguage : "", gitInit: gitInit, into: folder)
            withAnimation(MagpieTheme.uiMotion) { self.result = result }
        } catch {
            errorText = "Couldn't export to \(folder.lastPathComponent). \(error.localizedDescription)"
        }
    }

    func stopImproving() {
        improving?.cancel()
        improving = nil
    }

    /// The default provider rewrites the draft, knowing what the collection holds.
    func improve() {
        guard improving == nil else { return }
        errorText = nil
        let draft = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let materials = assets
            .filter { !$0.isTrash && !$0.isDeleted }
            .prefix(40)
            .map { asset -> String in
                var line = "- \(asset.title) [\(asset.assetType.rawValue)]"
                if !asset.prompt.isEmpty { line += ": \(asset.prompt.prefix(120))" }
                return line
            }
            .joined(separator: "\n")

        let system = "You are an expert at writing concise build briefs for AI coding agents. " +
            "Given a rough goal and the project's reference materials, produce a clear, specific brief " +
            "(3–6 sentences) the agent can build from: what to build, the look/stack where implied, and key features. " +
            "Keep the user's intent. Return ONLY the brief — no preamble, no markdown headings."
        let user = """
        Draft goal:
        \(draft.isEmpty ? "(empty — propose a brief based on the materials)" : draft)

        Project materials:
        \(materials.isEmpty ? "(none)" : materials)
        """

        improving = Task {
            do {
                let text = try await AIClient.chat(system: system, user: user)
                guard !Task.isCancelled else { return }
                previousGoal = goal
                goal = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                guard !Task.isCancelled else { return }
                errorText = error.localizedDescription
            }
            improving = nil
        }
    }
}

// MARK: - Panel

struct ExportPanel: View {
    @Bindable var session: ExportSession
    @AppStorage(AIFeatures.briefKey) private var briefAIEnabled = true
    @FocusState private var isFocused: Bool

    var body: some View {
        if let result = session.result {
            ExportedView(target: session.target, result: result)
                .dialogPanel(width: DialogMetrics.exported)
                .transition(.opacity)
        } else {
            // A narrow window has room for the form only.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    form.frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity)
                    preview.frame(width: 290)
                }
                form.frame(idealWidth: 240, maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .dialogPanel(width: DialogMetrics.export)
            .onAppear { isFocused = true }
            .transition(.opacity)
        }
    }

    private func label(_ text: String) -> some View {
        SettingsSectionLabel(text).padding(.leading, 2).frame(height: 18)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("What are you building?")
            goalField
            if let errorText = session.errorText {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundStyle(ControlColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsGroup {
                if !session.designLanguage.isEmpty {
                    option("Design language", "Colors, type and shapes", isOn: $session.includesDesign)
                    SettingsDivider()
                }
                option("Git repository", "With a first commit", isOn: $session.gitInit)
            }
            .padding(.top, 8)
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            label(session.target == .claudeCode ? "What Claude gets" : "What goes in the folder")
            PackPreview(folderName: ContextPackExporter.folderName(for: session.collectionName),
                        entries: ContextPackExporter.contents(of: session.assets, target: session.target, hasDesign: session.sendsDesign))
        }
    }

    private var goalField: some View {
        TextEditor(text: $session.goal)
            .font(.system(size: 14))
            .foregroundStyle(ControlColor.ink)
            .textEditorStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .focused($isFocused)
            .accessibilityLabel("What are you building?")
            .overlay(alignment: .topLeading) {
                if session.goal.isEmpty {
                    Text("A landing page for my app, for indie developers. Leave it empty and the agent decides from your saves.")
                        .font(.system(size: 14))
                        .foregroundStyle(ControlColor.muted)
                        // Where NSTextView starts its first line.
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 9)
            .padding(.top, 12)
            // The buttons stand below the text, not on it.
            .padding(.bottom, briefAIEnabled ? 42 : 10)
            .frame(height: 128)
            .fieldSurface(focused: isFocused, radius: SettingsMetrics.groupRadius)
            .overlay(alignment: .bottomTrailing) {
                if briefAIEnabled { improveButtons.padding(8) }
            }
    }

    private var improveButtons: some View {
        HStack(spacing: 12) {
            if session.improving != nil {
                Text("Improving…").font(.system(size: 12)).foregroundStyle(ControlColor.muted)
                SmallPill(title: "Stop", role: .quiet) { session.stopImproving() }
            } else {
                if let previousGoal = session.previousGoal {
                    TextButton(title: "Undo", size: 12) {
                        session.goal = previousGoal
                        session.previousGoal = nil
                    }
                }
                SmallPill(title: "Improve", icon: .generate, role: .quiet) { session.improve() }
                    .help("Your default AI provider turns this into a clear brief")
            }
        }
    }

    private func option(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        SettingsRow(title: title, subtitle: detail, isCompact: true) {
            MagpieSwitch(isOn: isOn).accessibilityLabel(title)
        }
    }
}

// MARK: - Menu

struct ExportMenu: View {
    let session: ExportSession
    let onClose: () -> Void

    var body: some View {
        if let result = session.result {
            HStack(spacing: 8) {
                PillButton(title: "Show in Finder", role: .quiet) { NSWorkspace.shared.activateFileViewerSelecting([result.folder]) }
                Spacer(minLength: 0)
                if session.target == .generic {
                    PillButton(title: "Done", action: onClose)
                } else {
                    PillButton(title: "Done", role: .quiet, action: onClose)
                    PillButton(title: "Open in Terminal") {
                        TerminalLauncher.open(result.folder, running: session.target == .claudeCode ? "claude \"start\"" : nil)
                    }
                }
            }
            .dialogMenu(width: DialogMetrics.exported)
        } else {
            HStack(spacing: 0) {
                BottomMenuButton(icon: .back, title: "Cancel", isOn: true, action: onClose)
                    .padding(.leading, -6)
                Text(session.target.exportTitle)
                    .font(.system(size: FloatingMetrics.menuText, weight: .medium))
                    .foregroundStyle(MagpieTheme.floatingInk)
                    .lineLimit(1)
                Spacer(minLength: 12)
                folderMenu
                PillButton(title: "Export") { session.export() }
                    .padding(.leading, 16)
            }
            .dialogMenu(width: DialogMetrics.export)
        }
    }

    private var folderMenu: some View {
        let name = session.folder.lastPathComponent
        return Menu {
            Button("Choose a folder…") { session.chooseFolder() }
            Button("Show \(name) in Finder") { NSWorkspace.shared.open(session.folder) }
        } label: {
            HStack(spacing: 6) {
                Text("Save in").foregroundStyle(MagpieTheme.floatingMuted)
                Text(name).fontWeight(.medium).foregroundStyle(MagpieTheme.floatingInk).lineLimit(1).frame(maxWidth: 160)
                    .fixedSize()
                MenuChevrons()
            }
            .font(.system(size: 13))
            .frame(height: FloatingMetrics.height)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(session.folder.path)
        .accessibilityLabel("Save in \(name)")
    }
}

/// Marks a word in the menu that opens a list.
struct MenuChevrons: View {
    var body: some View {
        Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(MagpieTheme.floatingMuted)
            .accessibilityHidden(true)
    }
}

// MARK: - Parts

/// Claude Code's own mark; plain symbols for the others.
struct ExportTargetIcon: View {
    let target: ExportTarget
    var size: CGFloat = 20

    var body: some View {
        switch target {
        case .claudeCode: BrandLogo(name: "claudecode", size: size)
        case .agentsMD: symbol("doc.text")
        case .generic: symbol("folder")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.8))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The folder as it will be.
private struct PackPreview: View {
    let folderName: String
    let entries: [ContextPackExporter.Entry]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(folderName, detail: "", isFolder: true).fontWeight(.medium)
            ForEach(entries) { entry in
                row(entry.name, detail: entry.detail, isFolder: entry.isFolder).padding(.leading, 20)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous).fill(ControlColor.glassGroup) }
    }

    private func row(_ name: String, detail: String, isFolder: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isFolder ? "folder.fill" : "doc")
                .font(.system(size: 12))
                .foregroundStyle(isFolder ? ControlColor.blue.opacity(0.75) : MagpieTheme.floatingMuted)
                .frame(width: 16)
            Text(name).foregroundStyle(ControlColor.ink).lineLimit(1)
            Spacer(minLength: 6)
            Text(detail).font(.system(size: 12)).foregroundStyle(MagpieTheme.floatingMuted).fixedSize()
        }
        .font(.system(size: 13))
        .frame(height: 28)
    }
}

/// The folder is there: how to start.
private struct ExportedView: View {
    let target: ExportTarget
    let result: ContextPackExporter.Result

    private var place: String { result.folder.deletingLastPathComponent().lastPathComponent }

    private var message: String {
        switch target {
        case .claudeCode: return "Saved in \(place). Claude reads the folder and starts building."
        case .agentsMD: return "Saved in \(place). Open your agent in the folder and say “start”."
        case .generic: return "Saved in \(place). README.md explains what is inside."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            folderPicture
                .padding(.top, 14)
                .padding(.bottom, 20)
            Text(target == .claudeCode ? "Ready for Claude Code" : "Your folder is ready")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ControlColor.ink)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            if let problem = result.gitProblem {
                Text("The Git repository couldn't be made. \(problem)")
                    .font(.system(size: 12))
                    .foregroundStyle(ControlColor.warning)
                    .lineLimit(4)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
            }
            if target != .generic {
                commandLine.padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var command: String {
        "cd \(TerminalLauncher.shortPath(result.folder))" + (target == .claudeCode ? " && claude \"start\"" : "")
    }

    private var commandLine: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(ControlColor.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(text: command) { isCopied, copy in
                IconButton(icon: isCopied ? .done : .copy, title: isCopied ? "Copied" : "Copy the command", action: copy)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 40)
        .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ControlColor.glassGroup) }
    }

    private var folderPicture: some View {
        Image(systemName: "folder.fill")
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(ControlColor.blue)
            .frame(width: 104)
            .overlay {
                if target == .claudeCode { BrandLogo(name: "claudecode", size: 36).offset(y: 8) }
            }
            .accessibilityHidden(true)
    }
}
