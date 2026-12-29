//
//  BrowserExtensionBridge.swift
//  Magpie
//
//  The app side of the Safari extension (folder `MagpieSafariExtension/`). The
//  extension's JavaScript posts small JSON requests to
//  http://127.0.0.1:4320/ext — "save this image", "save this page", "which
//  collections are there" — and this bridge carries them out on the app's own
//  ModelContext (through MCPLibraryService), so the grid updates live.
//
//  Security: loopback only, POST only, and every request must carry the
//  `X-Magpie-Extension` header. A web page can't send that header to another
//  origin without a CORS preflight, and preflights are only answered for
//  extension origins (safari-web-extension://…), so ordinary websites can't save
//  into — or read from — the library. Only library operations are exposed.
//

import AppKit
import Foundation
import SafariServices
import SwiftData

@MainActor
@Observable
final class BrowserExtensionBridge {
    static let shared = BrowserExtensionBridge()

    static let enabledKey = "safariExtensionEnabled"
    static let port: UInt16 = 4320
    static let extensionBundleID = "com.manath.magpie.SafariExtension"

    private(set) var isRunning = false
    private(set) var lastError: String?

    private var container: ModelContainer?
    private var server: MCPHTTPServer?
    private var service: MCPLibraryService?
    /// Running auto-tag jobs, so the extension can wait for the tags to show them.
    private var tagJobs: [UUID: Task<[String], Never>] = [:]

    private init() {}

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    // MARK: - Lifecycle

    func configure(container: ModelContainer) {
        self.container = container
    }

    func startIfEnabled() {
        if isEnabled { start() }
    }

    func apply(enabled: Bool) {
        enabled ? start() : stop()
    }

    func start() {
        guard let container, server == nil else { return }
        lastError = nil
        let service = MCPLibraryService(container: container)
        let http = MCPHTTPServer(port: Self.port, path: "/ext",
                                 authorize: Self.authorize, preflight: Self.preflight)
        do {
            try http.start(handler: { [weak self] request in
                guard let self else { return .text("Unavailable", status: 503) }
                return await self.handle(request)
            }, onStatus: { running, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isRunning = running
                    if let error, !running { self.lastError = error }
                }
            })
            self.service = service
            self.server = http
            self.isRunning = true
        } catch {
            lastError = "Couldn't listen on port \(Self.port): \(error.localizedDescription)"
            isRunning = false
        }
    }

    func stop() {
        server?.stop()
        server = nil
        service = nil
        isRunning = false
    }

    /// Opens Safari's Extensions settings with Magpie selected.
    static func openSafariExtensionSettings() {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: extensionBundleID) { _ in }
    }

    // MARK: - Access rules (run on the network queue)

    nonisolated private static func isExtensionOrigin(_ origin: String?) -> Bool {
        guard let origin = origin?.lowercased() else { return false }
        return origin.hasPrefix("safari-web-extension://")
            || origin.hasPrefix("chrome-extension://")
            || origin.hasPrefix("moz-extension://")
    }

    nonisolated private static func authorize(_ request: MCPHTTPServer.HTTPRequest) -> Bool {
        guard request.headers["x-magpie-extension"] == "1" else { return false }
        // Extensions send their own origin (or none). A web page's origin is refused.
        if let origin = request.headers["origin"], !isExtensionOrigin(origin) { return false }
        return true
    }

    nonisolated private static func preflight(_ request: MCPHTTPServer.HTTPRequest) -> MCPHTTPServer.HTTPResponse? {
        guard let origin = request.headers["origin"], isExtensionOrigin(origin) else { return nil }
        return MCPHTTPServer.HTTPResponse(status: 204, headers: corsHeaders(origin), body: Data())
    }

    nonisolated private static func corsHeaders(_ origin: String) -> [String: String] {
        [
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Methods": "POST, OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type, X-Offprint-Extension",
            "Access-Control-Max-Age": "600",
            "Vary": "Origin",
        ]
    }

    // MARK: - Requests

    private struct Request: Decodable {
        let action: String
        var libraryID: String?
        var collection: String?
        // saveImage
        var src: String?
        var dataBase64: String?
        var mime: String?
        var alt: String?
        var pageURL: String?
        var pageTitle: String?
        var keepLink: Bool?
        var autoTag: Bool?
        // savePage
        var url: String?
        var title: String?
        // createCollection
        var name: String?
        // awaitTags / undo / open
        var id: String?
        var ids: [String]?
    }

    private func handle(_ http: MCPHTTPServer.HTTPRequest) async -> MCPHTTPServer.HTTPResponse {
        var response: MCPHTTPServer.HTTPResponse
        do {
            let request = try JSONDecoder().decode(Request.self, from: http.body)
            response = .json(try JSONSerialization.data(withJSONObject: try await perform(request)))
        } catch let error as DecodingError {
            response = Self.failure("Bad request: \(error.localizedDescription)", status: 400)
        } catch {
            response = Self.failure(error.localizedDescription, status: 200)
        }
        if let origin = http.headers["origin"], Self.isExtensionOrigin(origin) {
            response.headers.merge(Self.corsHeaders(origin)) { _, new in new }
        }
        return response
    }

    private static func failure(_ message: String, status: Int) -> MCPHTTPServer.HTTPResponse {
        let body = (try? JSONSerialization.data(withJSONObject: ["ok": false, "error": message])) ?? Data()
        return .json(body, status: status)
    }

    private func perform(_ r: Request) async throws -> [String: Any] {
        guard let service, let ctx = container?.mainContext else {
            throw MCPServiceError.badInput("Offprint is still starting up.")
        }
        let libraryID = validLibrary(r.libraryID, ctx: ctx)

        switch r.action {
        case "status":
            let libraries = service.listLibraries()
            return [
                "ok": true,
                "app": "Offprint",
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                "libraryID": libraryID?.uuidString ?? libraries.first(where: \.isActive)?.id ?? "",
                "libraries": libraries.map { ["id": $0.id, "name": $0.name] },
                "collections": service.listCollections(libraryID: libraryID).map(\.name),
                "autoTagAvailable": Self.autoTagAvailable,
            ]

        case "createCollection":
            let col = try service.createCollection(name: r.name ?? "", libraryID: libraryID)
            return ["ok": true, "name": col.name]

        case "saveImage":
            return try await saveImage(r, libraryID: libraryID, service: service)

        case "savePage":
            let asset = try await service.addWebLink(urlString: r.url ?? "", title: nonEmpty(r.title),
                                                     collection: r.collection, notes: "", tags: [],
                                                     libraryID: libraryID)
            return ["ok": true, "id": asset.id, "title": asset.title]

        case "awaitTags":
            guard let raw = r.id, let id = UUID(uuidString: raw), let job = tagJobs[id] else {
                return ["ok": true, "tags": [String]()]
            }
            let tags = await job.value
            tagJobs[id] = nil
            return ["ok": true, "tags": tags]

        case "undo":
            let ids = Set((r.ids ?? [r.id].compactMap { $0 }).compactMap(UUID.init(uuidString:)))
            let assets = ((try? ctx.fetch(FetchDescriptor<AssetItem>())) ?? []).filter { ids.contains($0.id) }
            for asset in assets { asset.isTrash = true; TrashCleaner.noteTrashed(asset.id) }
            try? ctx.save()
            return ["ok": true, "removed": assets.count]

        case "open":
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                window.makeKeyAndOrderFront(nil)
            }
            return ["ok": true]

        default:
            throw MCPServiceError.badInput("Unknown action \(r.action).")
        }
    }

    private func saveImage(_ r: Request, libraryID: UUID?, service: MCPLibraryService) async throws -> [String: Any] {
        let src = r.src ?? ""
        let source: MCPImageSource
        if let b64 = r.dataBase64, !b64.isEmpty {
            guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !data.isEmpty else {
                throw MCPServiceError.badInput("The image data couldn't be read.")
            }
            source = .base64(data, ext: try Self.fileExtension(mime: r.mime, src: src))
        } else if let url = URL(string: src), url.scheme == "http" || url.scheme == "https" {
            source = .remoteURL(url)
        } else {
            throw MCPServiceError.badInput("This image can't be saved.")
        }

        let keepLink = r.keepLink ?? true
        let asset = try await service.addImage(
            source,
            title: Self.title(alt: r.alt, src: src, pageTitle: r.pageTitle),
            collection: r.collection,
            prompt: "",
            tags: [],
            libraryID: libraryID,
            sourceURL: keepLink ? (r.pageURL ?? "") : "",
            referer: r.pageURL
        )

        var tagging = false
        if r.autoTag ?? true, Self.autoTagAvailable, asset.type == "image" || asset.type == "gif",
           let id = UUID(uuidString: asset.id), let item = findAsset(id) {
            tagging = true
            tagJobs[id] = Task { @MainActor in
                guard let tags = try? await AIClient.suggestTags(for: item) else { return [] }
                for tag in tags where !item.tags.contains(tag) { item.tags.append(tag) }
                try? item.modelContext?.save()
                return tags
            }
        }
        return ["ok": true, "id": asset.id, "title": asset.title, "tagging": tagging]
    }

    // MARK: - Helpers

    private static var autoTagAvailable: Bool {
        let on = UserDefaults.standard.object(forKey: AIFeatures.autoTagKey) as? Bool ?? true
        return on && AIClient.resolveDefault() != nil
    }

    /// A library id from the extension, if it still exists; nil means "the active one".
    private func validLibrary(_ raw: String?, ctx: ModelContext) -> UUID? {
        guard let raw, let id = UUID(uuidString: raw) else { return nil }
        let libs = (try? ctx.fetch(FetchDescriptor<Library>())) ?? []
        return libs.contains { $0.id == id } ? id : nil
    }

    private func findAsset(_ id: UUID) -> AssetItem? {
        ((try? container?.mainContext.fetch(FetchDescriptor<AssetItem>())) ?? nil)?.first { $0.id == id }
    }

    private func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func fileExtension(mime: String?, src: String) throws -> String {
        let m = (mime ?? "").lowercased()
        if m.contains("svg") { throw MCPServiceError.badInput("SVG images aren't supported yet.") }
        if m.contains("png") { return "png" }
        if m.contains("jpeg") || m.contains("jpg") { return "jpg" }
        if m.contains("gif") { return "gif" }
        if m.contains("webp") { return "webp" }
        if m.contains("heic") { return "heic" }
        if m.contains("avif") { return "avif" }
        if m.contains("mp4") { return "mp4" }
        if m.contains("quicktime") { return "mov" }
        let ext = (URL(string: src)?.pathExtension ?? "").lowercased()
        let known = ["png", "jpg", "jpeg", "gif", "webp", "heic", "avif", "bmp", "tiff", "mp4", "mov", "m4v"]
        return known.contains(ext) ? (ext == "jpeg" ? "jpg" : ext) : "png"
    }

    /// Alt text when the page gave a real one, else a readable file name, else the page title.
    private static func title(alt: String?, src: String, pageTitle: String?) -> String {
        let cleanAlt = (alt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanAlt.count >= 3 { return String(cleanAlt.prefix(80)) }

        let file = URL(string: src)?.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? ""
        let words = file.replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let letters = words.filter(\.isLetter).count
        let looksLikeHash = words.range(of: "^[0-9a-fA-F]{12,}$", options: .regularExpression) != nil
        if letters >= 3, words.count <= 48, !looksLikeHash, !words.contains(" ") || letters * 2 > words.count {
            return words
        }
        let page = (pageTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return page.isEmpty ? "Image" : String(page.prefix(80))
    }
}
