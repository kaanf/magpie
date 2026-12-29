//
//  TerminalLauncher.swift
//  Magpie
//
//  Opens Terminal in an exported folder, optionally with a command running. A
//  small `.command` script, not AppleScript: that would ask the user to let
//  Magpie control Terminal.
//

import AppKit

enum TerminalLauncher {
    static func open(_ folder: URL, running command: String?) {
        let script = """
        #!/bin/zsh -il
        rm -f -- "$0"
        cd -- \(quoted(folder.path)) || exit 1
        clear
        \(command ?? "")
        exec /bin/zsh -il
        """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Offprint-\(UUID().uuidString.prefix(8)).command")
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            NSWorkspace.shared.open(folder)
        }
    }

    /// The path as it is typed: "~/Projects/ideas", quoted only where needed.
    static func shortPath(_ folder: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        let isInHome = folder.path.hasPrefix(home)
        let rest = isInHome ? String(folder.path.dropFirst(home.count)) : folder.path
        let isPlain = rest.allSatisfy { $0.isLetter || $0.isNumber || "/-_.".contains($0) }
        return (isInHome ? "~/" : "") + (isPlain ? rest : quoted(rest))
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
