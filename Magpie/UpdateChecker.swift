//
//  UpdateChecker.swift
//  Magpie
//
//  Looks at the project's GitHub releases for a newer version. It only tells the
//  user and opens the download page; it never installs anything itself. The
//  request carries nothing about the user or their library.
//

import AppKit
import Observation

@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    static let autoKey = "updates.autoCheck"
    private static let lastCheckKey = "updates.lastCheck"
    private static let announcedKey = "updates.announcedVersion"

    static let repository = URL(string: "https://github.com/kaanf/magpie")!
    static let releasesPage = URL(string: "https://github.com/kaanf/magpie/releases")!
    static let acknowledgements = URL(string: "https://github.com/kaanf/magpie#license")!
    private static let api = URL(string: "https://api.github.com/repos/kaanf/magpie/releases/latest")!

    enum State: Equatable {
        case idle, checking, upToDate, failed
        case available(version: String, page: URL)
    }

    private(set) var state: State = .idle
    private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: lastCheckKey) as? Date

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    private struct Release: Decodable {
        let tag_name: String
        let html_url: URL
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        do {
            var request = URLRequest(url: Self.api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name

            lastCheck = Date()
            UserDefaults.standard.set(lastCheck, forKey: Self.lastCheckKey)
            let isNewer = version.compare(Self.currentVersion, options: .numeric) == .orderedDescending
            state = isNewer ? .available(version: version, page: release.html_url) : .upToDate
        } catch {
            state = .failed
        }
    }

    /// At launch, at most once a day. Speaks up only for a version it hasn't
    /// announced before; failures stay silent.
    func checkAtLaunch() async {
        guard UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true, state == .idle else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 86_400 { return }
        await check()
        guard case .available(let version, let page) = state,
              UserDefaults.standard.string(forKey: Self.announcedKey) != version else { return }
        UserDefaults.standard.set(version, forKey: Self.announcedKey)

        let alert = NSAlert()
        alert.messageText = "Offprint \(version) is available"
        alert.informativeText = "You have \(Self.currentVersion). You can also get it later from Settings → About."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
    }
}
