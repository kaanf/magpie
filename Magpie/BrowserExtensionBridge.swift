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
    #if DEBUG
    /// `-debugBridgePort 4399`: the bridge of a test store, next to the real app.
    static let debugPort = UInt16(exactly: UserDefaults.standard.integer(forKey: "debugBridgePort")).flatMap { $0 > 0 ? $0 : nil }
    static let port: UInt16 = debugPort ?? 4320
    #else
    static let port: UInt16 = 4320
    #endif
    static let extensionBundleID = "com.manath.magpie.SafariExtension"

    private(set) var isRunning = false
    private(set) var lastError: String?

    private var container: ModelContainer?
    private var server: MCPHTTPServer?
    private var service: MCPLibraryService?
    /// Collection covers for the extension's list (JPEG, base64), by file.
    private var covers: [String: String] = [:]
    private var videoJobs: [String: VideoJob] = [:]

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
            "Access-Control-Allow-Headers": "Content-Type, X-Magpie-Extension",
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
        // saveVideo: files and playlists the page loaded, and the video's length
        var sources: [String]?
        var duration: Double?
        // savePage; in status: the page the menu stands on
        var url: String?
        var title: String?
        // createCollection
        var name: String?
        // undo; videoJob and stopVideo: the job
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
            throw MCPServiceError.badInput("Cumulus is still starting up.")
        }
        let libraryID = validLibrary(r.libraryID, ctx: ctx)

        switch r.action {
        case "status":
            return await status(libraryID: libraryID ?? LibraryManager.activeLibraryID, pageURL: r.url, ctx: ctx)

        case "createCollection":
            let col = try service.createCollection(name: r.name ?? "", libraryID: libraryID)
            return ["ok": true, "name": col.name]

        case "saveImage":
            return try await saveImage(r, libraryID: libraryID, service: service)

        case "saveVideo":
            return try startVideo(r, libraryID: libraryID, service: service)

        case "videoJob":
            return try videoJob(r.id)

        case "stopVideo":
            videoJobs.removeValue(forKey: r.id ?? "")?.task?.cancel()
            return ["ok": true]

        case "savePage":
            let asset = try await service.addWebLink(urlString: r.url ?? "", title: nonEmpty(r.title),
                                                     collection: r.collection, notes: "", tags: [],
                                                     libraryID: libraryID)
            return ["ok": true, "id": asset.id, "title": asset.title]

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

    /// What the menu on the page needs: the collections with their covers, the theme,
    /// where new saves go, and whether this page is in the library already.
    private func status(libraryID: UUID?, pageURL: String?, ctx: ModelContext) async -> [String: Any] {
        let collections = ((try? ctx.fetch(FetchDescriptor<AssetCollection>())) ?? [])
            .filter { $0.libraryID == libraryID }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let saves = ((try? ctx.fetch(FetchDescriptor<AssetItem>(sortBy: [SortDescriptor(\.dateAdded, order: .reverse)]))) ?? [])
            .filter { $0.libraryID == libraryID && !$0.isTrash }

        // Read everything from the models before the first wait: they can change meanwhile.
        let places = collections.map { collection in
            (name: collection.name, emoji: collection.emoji,
             path: collection.emoji == nil ? saves.first { $0.hasPicture && $0.inCollection(collection.name) }?.relativeFilePath : nil)
        }
        let defaultID = UserDefaults.standard.string(forKey: NewSaves.collectionKey(for: libraryID))
        var answer: [String: Any] = ["ok": true, "theme": ThemeStore.shared.mode.rawValue]
        answer["defaultCollection"] = collections.first { $0.id.uuidString == defaultID }?.name
        if let page = pageURL.map(Self.withoutFragment), !page.isEmpty,
           let saved = saves.first(where: { $0.assetType == .webLink && Self.withoutFragment($0.sourceURL) == page }) {
            answer["savedOn"] = Self.day(saved.dateAdded)
        }

        var list: [[String: String]] = []
        for place in places {
            var entry = ["name": place.name]
            entry["emoji"] = place.emoji
            if let path = place.path { entry["cover"] = await cover(path) }
            list.append(entry)
        }
        answer["places"] = list
        return answer
    }

    /// 60 px: a 20 pt circle on a 2x screen, with a little to spare.
    private func cover(_ path: String) async -> String? {
        if let ready = covers[path] { return ready }
        guard let image = await ImageCache.shared.thumbnail(for: path, maxSize: 200),
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let canvas = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let scale = 60 / CGFloat(min(source.width, source.height))
        let size = CGSize(width: CGFloat(source.width) * scale, height: CGFloat(source.height) * scale)
        canvas.setFillColor(gray: 0.93, alpha: 1)   // under a transparent cutout
        canvas.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
        canvas.interpolationQuality = .high
        canvas.draw(source, in: CGRect(x: (60 - size.width) / 2, y: (60 - size.height) / 2, width: size.width, height: size.height))
        guard let small = canvas.makeImage(),
              let jpeg = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { return nil }
        let encoded = jpeg.base64EncodedString()
        covers[path] = encoded
        return encoded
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

        if r.autoTag ?? true { autoTag(asset) }
        return ["ok": true, "id": asset.id, "title": asset.title]
    }

    private func autoTag(_ asset: MCPAssetDTO) {
        guard Self.autoTagAvailable, let id = UUID(uuidString: asset.id), let item = findAsset(id), item.canBeTaggedByAI else { return }
        Task { @MainActor in
            guard let tags = try? await AIClient.suggestTags(for: item), item.modelContext != nil else { return }
            for tag in tags where !item.tags.contains(tag) { item.tags.append(tag) }
            try? item.modelContext?.save()
        }
    }

    // MARK: - Videos

    /// A video takes longer than one request may: the extension starts it and then asks how far it is.
    private final class VideoJob {
        var progress = 0.0
        var result: Result<MCPAssetDTO, Error>?
        var task: Task<Void, Never>?
    }

    private func startVideo(_ r: Request, libraryID: UUID?, service: MCPLibraryService) throws -> [String: Any] {
        let sources = (r.sources ?? []).compactMap(URL.init(string:)).filter { $0.scheme == "https" || $0.scheme == "http" }
        guard !sources.isEmpty else { throw VideoDownloadError.notFound }
        let key = UUID().uuidString
        let job = VideoJob()
        videoJobs[key] = job
        let download = VideoDownload(sources: sources, duration: r.duration, referer: r.pageURL) { [job] progress in
            Task { @MainActor in job.progress = progress }
        }
        // Without the app's own library the save goes where the person was when they pressed Save.
        let library = libraryID ?? LibraryManager.activeLibraryID
        let title = Self.title(alt: r.alt, src: "", pageTitle: r.pageTitle, fallback: "Video")
        job.task = Task { [weak self] in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("video-\(key)")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = try await download.run(in: folder)
                try Task.checkCancellation()
                // The library names its copy after this file.
                let name = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: " ")
                    .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                let named = folder.appendingPathComponent("\(name.isEmpty ? "Video" : String(name.prefix(60))).\(file.pathExtension)")
                try FileManager.default.moveItem(at: file, to: named)
                let asset = try await service.addImage(
                    .localPath(named.path), title: title,
                    collection: r.collection, prompt: "", tags: [], libraryID: library, sourceURL: r.pageURL ?? "")
                self?.autoTag(asset)
                job.result = .success(asset)
            } catch {
                job.result = .failure(error is VideoDownloadError ? error : VideoDownloadError.failed)
            }
            try? FileManager.default.removeItem(at: folder)
            // Nobody asked for the answer: Safari stopped the extension.
            try? await Task.sleep(for: .seconds(120))
            self?.videoJobs[key] = nil
        }
        return ["ok": true, "job": key]
    }

    private func videoJob(_ key: String?) throws -> [String: Any] {
        guard let key, let job = videoJobs[key] else { throw VideoDownloadError.failed }
        guard let result = job.result else { return ["ok": true, "progress": job.progress] }
        videoJobs[key] = nil
        let asset = try result.get()
        return ["ok": true, "id": asset.id, "title": asset.title]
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

    private static func withoutFragment(_ url: String) -> String {
        String(url.prefix { $0 != "#" })
    }

    /// "today", "28 December", or with the year when it was another one.
    private static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "today" }
        let isThisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        let format = Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.wide)
        return date.formatted(isThisYear ? format : format.year())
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
    private static func title(alt: String?, src: String, pageTitle: String?, fallback: String = "Image") -> String {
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
        return page.isEmpty ? fallback : String(page.prefix(80))
    }
}
