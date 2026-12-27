//
//  ExportSheet.swift
//  Magpie
//
//  Export a collection as a build pack: what should be built from it, what goes
//  along and where to; then, in the same card, the finished folder and the
//  command that starts the work.
//  (Design: Cape → "Redesign flow" → 13.2, 13.3)
//

import SwiftUI
import AppKit

struct ExportSheet: View {
    let target: ExportTarget
    let collectionName: String
    let assets: [AssetItem]
    /// Empty when the collection has none.
    let designLanguage: String

    @Environment(\.sheetDismiss) private var dismiss
    @AppStorage(AIFeatures.briefKey) private var briefAIEnabled = true
    @AppStorage(ExportFolder.key) private var folderPath = ""

    @State private var goal = ""
    @FocusState private var isFocused: Bool
    /// Before "Improve" rewrote it.
    @State private var previousGoal: String?
    @State private var improving: Task<Void, Never>?
    @State private var includesDesign = true
    @State private var gitInit = false
    @State private var errorText: String?
    @State private var result: ContextPackExporter.Result?

    private var folder: URL {
        folderPath.isEmpty ? ExportFolder.initial : URL(fileURLWithPath: folderPath, isDirectory: true)
    }
    private var sendsDesign: Bool { includesDesign && !designLanguage.isEmpty }

    var body: some View {
        Group {
            if let result {
                ExportedCard(target: target, result: result) { dismiss() }
                    .sheetCard(width: 460)
            } else {
                form.sheetCard(width: 720)
            }
        }
        .onDisappear { improving?.cancel() }
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                ExportTargetIcon(target: target, size: 22)
                Text(target.exportTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ControlColor.ink)
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("What are you building?")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ControlColor.ink)
                    goalField
                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 12))
                            .foregroundStyle(ControlColor.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    options
                }
                .frame(maxWidth: .infinity)
                PackPreview(folderName: ContextPackExporter.folderName(for: collectionName),
                            entries: ContextPackExporter.contents(of: assets, target: target, hasDesign: sendsDesign))
                    .frame(width: 262)
            }
            .fixedSize(horizontal: false, vertical: true)
            footer
        }
        .onAppear { isFocused = true }
    }

    private var goalField: some View {
        TextEditor(text: $goal)
            .font(.system(size: 13))
            .foregroundStyle(ControlColor.ink)
            .textEditorStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .focused($isFocused)
            .overlay(alignment: .topLeading) {
                if goal.isEmpty {
                    Text("A landing page for my app, for indie developers. Next.js and Tailwind. Leave it empty and the agent decides from your saves.")
                        .font(.system(size: 13))
                        .foregroundStyle(ControlColor.muted)
                        // Where NSTextView starts its first line.
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 7)
            .padding(.top, 10)
            // The buttons stand below the text, not on it.
            .padding(.bottom, briefAIEnabled ? 44 : 8)
            .frame(height: 142)
            .fieldSurface(focused: isFocused)
            .overlay(alignment: .bottomTrailing) {
                if briefAIEnabled { improveButtons.padding(8) }
            }
    }

    private var improveButtons: some View {
        HStack(spacing: 12) {
            if improving != nil {
                Text("Improving…").font(.system(size: 12)).foregroundStyle(ControlColor.muted)
                SmallPill(title: "Stop", role: .quiet) { stopImproving() }
            } else {
                if let previousGoal {
                    TextButton(title: "Undo", size: 12) {
                        goal = previousGoal
                        self.previousGoal = nil
                    }
                }
                SmallPill(title: "Improve", icon: .generate, role: .quiet) { improve() }
                    .help("Your default AI provider turns this into a clear brief")
            }
        }
    }

    private var options: some View {
        VStack(spacing: 0) {
            if !designLanguage.isEmpty {
                option("Include design language", "The agent follows its colors, type and shapes", isOn: $includesDesign)
                Rectangle().fill(ControlColor.line).frame(height: 0.5)
            }
            option("Start a Git repository", "With the first commit made", isOn: $gitInit)
        }
        .padding(.top, 4)
    }

    private func option(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(ControlColor.ink)
                Text(detail).font(.system(size: 12)).foregroundStyle(ControlColor.muted)
            }
        }
        .toggleStyle(.magpie)
        .frame(height: 50)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("Save in").font(.system(size: 13)).foregroundStyle(ControlColor.muted)
            PopUpMenu(title: folder.lastPathComponent, width: 150) {
                Button("Choose a folder…") { chooseFolder() }
                Button("Show \(folder.lastPathComponent) in Finder") { NSWorkspace.shared.open(folder) }
            }
            .help(folder.path)
            Spacer()
            PillButton(title: "Cancel", role: .quiet) { dismiss() }
            PillButton(title: "Export") { export() }
        }
    }

    // MARK: Actions

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { folderPath = url.path }
    }

    private func export() {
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

    private func stopImproving() {
        improving?.cancel()
        improving = nil
    }

    /// The default provider rewrites the draft, knowing what the collection holds.
    private func improve() {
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
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MagpieTheme.fg(0.05)) }
    }

    private func row(_ name: String, detail: String, isFolder: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isFolder ? "folder.fill" : "doc")
                .font(.system(size: 12))
                .foregroundStyle(isFolder ? ControlColor.blue.opacity(0.75) : ControlColor.muted)
                .frame(width: 16)
            Text(name).foregroundStyle(ControlColor.ink).lineLimit(1)
            Spacer(minLength: 6)
            Text(detail).font(.system(size: 12)).foregroundStyle(ControlColor.muted).fixedSize()
        }
        .font(.system(size: 13))
        .frame(height: 27)
    }
}

/// The folder is there: how to start.
private struct ExportedCard: View {
    let target: ExportTarget
    let result: ContextPackExporter.Result
    let onDone: () -> Void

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
                .foregroundStyle(ControlColor.muted)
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
            HStack(spacing: 8) {
                PillButton(title: "Show in Finder", role: .quiet) { NSWorkspace.shared.activateFileViewerSelecting([result.folder]) }
                Spacer()
                if target == .generic {
                    PillButton(title: "Done", action: onDone)
                } else {
                    PillButton(title: "Done", role: .quiet, action: onDone)
                    PillButton(title: "Open in Terminal") {
                        TerminalLauncher.open(result.folder, running: target == .claudeCode ? "claude \"start\"" : nil)
                    }
                }
            }
            .padding(.top, 22)
        }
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
        .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MagpieTheme.fg(0.05)) }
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
