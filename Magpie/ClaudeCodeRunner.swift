//
//  ClaudeCodeRunner.swift
//  Magpie
//
//  The "Claude Code (subscription)" AI provider. Instead of calling an HTTP API
//  with a key, Magpie runs the user's own installed `claude` CLI in print mode
//  (`claude -p`). Claude Code uses whatever account the user signed in with
//  (Pro / Max), so no API key is needed and Magpie never sees any credentials.
//
//  Each call is locked down:
//  • runs in a fresh, empty temp folder (no project CLAUDE.md, no repo access);
//  • `--setting-sources ""` → the user's hooks/plugins/settings are not loaded;
//  • `--strict-mcp-config` → no MCP servers are started;
//  • tools: none for text, only `Read` for image calls (the image is copied into
//    the temp folder, so that is all there is to read);
//  • `--no-session-persistence` → nothing is added to the user's session history.
//

import Foundation

enum ClaudeCodeRunner {

    /// Model aliases Claude Code accepts; each maps to the latest model of its tier.
    static let modelAliases = ["sonnet", "haiku", "opus", "fable"]
    static let defaultModel = "sonnet"

    enum RunnerError: LocalizedError {
        case notInstalled
        case notSignedIn
        case timedOut
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Claude Code isn't installed. See Settings → CLI Agents for how to install it."
            case .notSignedIn:
                return "Claude Code isn't signed in. Run `claude` in Terminal and use /login."
            case .timedOut:
                return "Claude Code took too long to answer."
            case .failed(let message):
                return message
            }
        }
    }

    // MARK: - Connection check

    /// "Test connection": confirms the CLI exists and is signed in, without
    /// spending any usage (`claude auth status` is a local check).
    static func connectionStatus() async -> ConnectionResult {
        guard let path = await executablePath() else {
            return .failure("Claude Code not found — install it first")
        }
        let result = await Task.detached {
            exec(path, args: ["auth", "status", "--json"], stdin: nil, cwd: nil, timeout: 20)
        }.value
        guard let root = try? JSONSerialization.jsonObject(with: result.out) as? [String: Any] else {
            return .failure("Couldn't read Claude Code's sign-in status")
        }
        guard root["loggedIn"] as? Bool == true else {
            return .failure("Not signed in — run `claude` in Terminal, then /login")
        }
        return .success(models: modelAliases)
    }

    // MARK: - Ask

    /// Sends one prompt to Claude Code and returns the text answer. Any `images`
    /// are copied next to Claude and it is told to read them (Claude Code views
    /// images through its Read tool).
    static func ask(prompt: String, system: String?, model: String,
                    images: [URL] = [], timeout: TimeInterval = 120) async throws -> String {
        guard let path = await executablePath() else { throw RunnerError.notInstalled }

        // A fresh empty folder per call: nothing of the user's is reachable.
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("magpie-claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        var fullPrompt = prompt
        var tools = ""
        if !images.isEmpty {
            var paths: [String] = []
            for (i, imageURL) in images.enumerated() {
                let ext = imageURL.pathExtension.isEmpty ? "png" : imageURL.pathExtension.lowercased()
                let dest = workDir.appendingPathComponent("image-\(i + 1).\(ext)")
                try FileManager.default.copyItem(at: imageURL, to: dest)
                paths.append(dest.path)
            }
            let list = paths.map { "- `\($0)`" }.joined(separator: "\n")
            fullPrompt = (images.count == 1
                ? "Use the Read tool to view the image file \(list.dropFirst(2)). "
                : "Use the Read tool to view each of these \(images.count) image files:\n\(list)\n\n") +
                "Then follow these instructions:\n\n" + prompt
            tools = "Read"
        }

        var args = [
            "-p",
            "--output-format", "json",
            "--model", model.isEmpty ? defaultModel : model,
            "--no-session-persistence",
            "--setting-sources", "",
            "--strict-mcp-config",
            "--tools", tools,
        ]
        if !tools.isEmpty { args += ["--allowedTools", tools] }
        if let system, !system.isEmpty { args += ["--append-system-prompt", system] }

        let promptToSend = fullPrompt
        let result = await Task.detached {
            exec(path, args: args, stdin: promptToSend, cwd: workDir, timeout: timeout)
        }.value

        if result.timedOut { throw RunnerError.timedOut }
        guard let root = try? JSONSerialization.jsonObject(with: result.out) as? [String: Any] else {
            let err = String(data: result.err, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw RunnerError.failed(err.isEmpty ? "Claude Code exited without an answer." : String(err.prefix(300)))
        }
        let text = (root["result"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if root["is_error"] as? Bool == true {
            let lower = text.lowercased()
            if lower.contains("/login") || lower.contains("not logged in") || lower.contains("invalid api key") {
                throw RunnerError.notSignedIn
            }
            throw RunnerError.failed(text.isEmpty ? "Claude Code reported an error." : text)
        }
        guard !text.isEmpty else { throw AIError.badResponse }
        return text
    }

    // MARK: - Locating the CLI

    private static var cachedPath: String?

    /// Absolute path of `claude` (found once via the user's login shell, then cached).
    private static func executablePath() async -> String? {
        if let cachedPath, FileManager.default.isExecutableFile(atPath: cachedPath) { return cachedPath }
        let found = await Task.detached { CLIAgentDetector.resolvePath(for: "claude") }.value
        cachedPath = found
        return found
    }

    // MARK: - Process

    nonisolated private struct ExecResult: Sendable {
        let out: Data
        let err: Data
        let timedOut: Bool
    }

    /// Runs the CLI synchronously (call off the main actor). stdout and stderr
    /// are drained on separate threads so neither pipe can fill up and stall.
    private nonisolated static func exec(_ path: String, args: [String], stdin input: String?,
                                         cwd: URL?, timeout: TimeInterval) -> ExecResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        if let cwd { process.currentDirectoryURL = cwd }

        // An app launched from Finder has a minimal PATH; npm-installed `claude`
        // needs `node` on it. Also drop the marker of a parent Claude Code session.
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        let extra = [(path as NSString).deletingLastPathComponent,
                     "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin",
                     "\(home)/.npm-global/bin", "\(home)/.volta/bin", "\(home)/.bun/bin",
                     "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        env["PATH"] = (extra + [env["PATH"] ?? ""]).filter { !$0.isEmpty }.joined(separator: ":")
        env.removeValue(forKey: "CLAUDECODE")
        process.environment = env

        let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = input == nil ? FileHandle.nullDevice : inPipe

        do { try process.run() } catch {
            return ExecResult(out: Data(), err: Data(error.localizedDescription.utf8), timedOut: false)
        }

        let group = DispatchGroup()
        nonisolated(unsafe) var outData = Data()
        nonisolated(unsafe) var errData = Data()
        group.enter()
        DispatchQueue.global().async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }

        if let input {
            let handle = inPipe.fileHandleForWriting
            DispatchQueue.global().async {
                try? handle.write(contentsOf: Data(input.utf8))
                try? handle.close()
            }
        }

        let timedOut = group.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            process.terminate()
            _ = group.wait(timeout: .now() + 3)
        }
        process.waitUntilExit()
        return ExecResult(out: outData, err: errData, timedOut: timedOut)
    }
}
