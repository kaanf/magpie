//
//  AIClient.swift
//  Magpie
//
//  Calls the user's default AI provider for the app's two AI features:
//  • chat(…)              — refine the export goal text (any provider).
//  • makeVariation(…)     — make an image variation (OpenAI / xAI / Gemini).
//  • suggestTags          — looks at a picture, or at frames of a GIF or video.
//  • describePrompt       — a vision call on an image.
//
//  The "Claude Code (subscription)" provider doesn't use HTTP at all: those
//  calls go through ClaudeCodeRunner, which runs the user's `claude` CLI.
//
//  Credentials/config are resolved from the same places Settings writes them
//  (Keychain via KeychainStore, prefs via AIProviderStore). Keys never leave the
//  request and are never logged.
//

import Foundation
import AppKit
import SwiftData

enum AIError: LocalizedError {
    case notConnected
    case http(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "No AI provider connected. Add a key in Settings → AI providers and set a default."
        case .http(let message):
            return message
        case .badResponse:
            return "The model returned no usable result."
        }
    }
}

/// The default provider plus the resolved key/base/model needed to call it.
struct ResolvedProvider {
    let provider: AIProvider
    let key: String
    let baseURL: String
    let model: String
}

enum AIClient {

    // MARK: - Resolve default provider

    @MainActor
    static func resolveDefault() -> ResolvedProvider? {
        guard let id = AIProviderStore().defaultProviderID, let provider = AIProvider.provider(id: id) else { return nil }
        return resolve(provider)
    }

    static func resolve(_ provider: AIProvider) -> ResolvedProvider? {
        let store = AIProviderStore()
        let key = store.apiKey(for: provider)
        if provider.kind.needsKey && key.isEmpty { return nil }
        // No model means the live list hasn't been loaded yet — not ready to call.
        let model = store.selectedModel(for: provider)
        if model.isEmpty { return nil }
        return ResolvedProvider(
            provider: provider, key: key,
            baseURL: trimSlash(store.baseURL(for: provider)),
            model: model
        )
    }

    /// The default provider is ready. Doesn't read its key.
    static var canChat: Bool {
        #if DEBUG
        if DebugSeed.fakesAI { return true }
        #endif
        let store = AIProviderStore()
        guard let id = store.defaultProviderID, let provider = AIProvider.provider(id: id) else { return false }
        return (!provider.kind.needsKey || store.hasKey(provider)) && !store.selectedModel(for: provider).isEmpty
    }

    /// Providers a one-off choice can be made from, the default one first.
    /// Those without a key are only here as the default: whether they work
    /// can't be told without trying.
    static var chatProviders: [AIProvider] {
        let store = AIProviderStore()
        let ready = AIProvider.all.filter {
            ($0.kind.needsKey ? store.hasKey($0) : $0.id == store.defaultProviderID) && !store.selectedModel(for: $0).isEmpty
        }
        let sorted = ready.filter { $0.id == store.defaultProviderID } + ready.filter { $0.id != store.defaultProviderID }
        #if DEBUG
        if sorted.isEmpty, DebugSeed.fakesAI { return ["claudecode", "gemini"].compactMap { AIProvider.provider(id: $0) } }
        #endif
        return sorted
    }

    // MARK: - Chat (text)

    /// Sends a system+user prompt to the default provider's chat model.
    static func chat(system: String, user: String) async throws -> String {
        #if DEBUG
        if DebugSeed.fakesAI {
            try await Task.sleep(for: .seconds(3))
            return "Build a landing page for a design tool, for indie developers. Next.js and Tailwind, one calm hero, three feature rows and a pricing table."
        }
        #endif
        guard let cfg = resolveDefault() else { throw AIError.notConnected }

        let url: URL
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body: [String: Any]

        switch cfg.provider.kind {
        case .openAICompatible:
            url = try makeURL("\(cfg.baseURL)/chat/completions")
            headers["Authorization"] = "Bearer \(cfg.key)"
            body = ["model": cfg.model, "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ]]
        case .anthropic:
            url = try makeURL("\(cfg.baseURL)/v1/messages")
            headers["x-api-key"] = cfg.key
            headers["anthropic-version"] = "2023-06-01"
            body = ["model": cfg.model, "max_tokens": 1500, "system": system,
                    "messages": [["role": "user", "content": user]]]
        case .gemini:
            url = try makeURL("\(cfg.baseURL)/models/\(cfg.model):generateContent?key=\(cfg.key)")
            body = ["contents": [["parts": [["text": user]]]],
                    "systemInstruction": ["parts": [["text": system]]]]
        case .ollama:
            url = try makeURL("\(cfg.baseURL)/api/chat")
            body = ["model": cfg.model, "stream": false, "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ]]
        case .claudeCode:
            return try await ClaudeCodeRunner.ask(prompt: user, system: system, model: cfg.model)
        }

        let data = try await post(url, headers: headers, body: body, timeout: 60)
        guard let text = parseChatText(data, kind: cfg.provider.kind), !text.isEmpty else {
            throw AIError.badResponse
        }
        return text
    }

    // MARK: - Image variation

    /// The model that edits images, by provider id. Checked against the
    /// providers' docs in December 2026; they retire these within a year or so.
    private static let imageModels = [
        "gemini": "gemini-3.1-flash-image",
        "openai": "gpt-image-2.6-sunburst",
        "xai": "grok-imagine-image-2.0",
    ]

    /// Providers with a key that can make images, the default one first.
    static var imageProviders: [AIProvider] {
        let all = ["gemini", "openai", "xai"].compactMap { AIProvider.provider(id: $0) }
        #if DEBUG
        if DebugSeed.fakesAI { return all }
        #endif
        let store = AIProviderStore()
        let ready = all.filter { store.hasKey($0) }
        return ready.filter { $0.id == store.defaultProviderID } + ready.filter { $0.id != store.defaultProviderID }
    }

    /// One variation of `image` (PNG data), as the provider returns it.
    static func makeVariation(of image: Data, instruction: String, provider: AIProvider) async throws -> Data {
        #if DEBUG
        if DebugSeed.fakesAI { return try await DebugSeed.fakeVariation(of: image) }
        #endif
        let store = AIProviderStore()
        let key = store.apiKey(for: provider)
        guard !key.isEmpty, let model = imageModels[provider.id] else { throw AIError.notConnected }
        let base = trimSlash(store.baseURL(for: provider))
        let encoded = image.base64EncodedString()

        if provider.kind == .gemini {
            let url = try makeURL("\(base)/models/\(model):generateContent?key=\(key)")
            let data = try await post(url, headers: ["Content-Type": "application/json"], body: ["contents": [["parts": [
                ["text": instruction],
                ["inline_data": ["mime_type": "image/png", "data": encoded]],
            ]]]], timeout: 180)
            let content = (json(data)?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any]
            for part in content?["parts"] as? [[String: Any]] ?? [] {
                // Gemini returns either inlineData (camelCase) or inline_data.
                let inline = (part["inlineData"] ?? part["inline_data"]) as? [String: Any]
                if let b64 = inline?["data"] as? String, let result = Data(base64Encoded: b64) { return result }
            }
            throw AIError.badResponse
        }

        let dataURL = "data:image/png;base64,\(encoded)"
        var body: [String: Any] = ["model": model, "prompt": instruction]
        if provider.id == "xai" {
            body["image"] = ["url": dataURL, "type": "image_url"]
        } else {
            body["images"] = [["image_url": dataURL]]
        }
        let data = try await post(try makeURL("\(base)/images/edits"),
                                  headers: ["Content-Type": "application/json", "Authorization": "Bearer \(key)"],
                                  body: body, timeout: 180)
        guard let first = (json(data)?["data"] as? [[String: Any]])?.first else { throw AIError.badResponse }
        if let b64 = first["b64_json"] as? String, let result = Data(base64Encoded: b64) { return result }
        if let address = first["url"] as? String, let url = URL(string: address) {
            return try await URLSession.shared.data(from: url).0
        }
        throw AIError.badResponse
    }

    // MARK: - Vision auto-tag

    /// Looks at a picture, or at a few frames of a GIF or a video, with the default
    /// provider's (vision-capable) chat model and returns 3–6 short topical tags,
    /// reusing the library's own ones where they fit. Throws if no provider is
    /// connected or there is no readable file.
    static func suggestTags(for asset: AssetItem) async throws -> [String] {
        guard let cfg = resolveDefault().map(forTagging) else { throw AIError.notConnected }
        guard !asset.relativeFilePath.isEmpty else { throw AIError.badResponse }
        let src = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
        guard FileManager.default.fileExists(atPath: src.path) else { throw AIError.badResponse }
        let isVideo = asset.assetType == .video
        let known = tagsInUse(near: asset)

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("magpie-tags-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }
        let frames = await MediaFrames.write(from: src, isVideo: isVideo, into: workDir)
        guard !frames.isEmpty else { throw AIError.badResponse }

        let text = try await visionChat(cfg: cfg,
                                        instruction: tagInstruction(frames: frames.count, isVideo: isVideo, known: known),
                                        images: frames.map { ($0, "image/jpeg") },
                                        timeout: frames.count > 1 ? 120 : 60)
        // The library's own spelling wins: "UI" stays "UI".
        let spelling = Dictionary(known.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let tags = parseTags(text).map { spelling[$0] ?? $0 }
        guard !tags.isEmpty else { throw AIError.badResponse }
        return tags
    }

    /// Tagging is a small job: on a Claude subscription the small model does it,
    /// whatever is chosen for the rest, so it uses less of the plan's limit.
    private static func forTagging(_ cfg: ResolvedProvider) -> ResolvedProvider {
        guard cfg.provider.kind == .claudeCode else { return cfg }
        return ResolvedProvider(provider: cfg.provider, key: cfg.key, baseURL: cfg.baseURL, model: "haiku")
    }

    private static func tagInstruction(frames: Int, isVideo: Bool, known: [String]) -> String {
        var text = "You are tagging a visual reference for a design library. "
        if frames > 1 {
            text += "The \(frames) images are frames of one \(isVideo ? "video" : "animated GIF"), in playing order. " +
                "Return 3 to 6 short lowercase tags (single words or two-word phrases) for the whole clip: " +
                "its subject, style, colours and mood, and what moves if the frames show it. "
        } else {
            text += "Look at the image and return 3 to 6 short lowercase tags (single words or two-word " +
                "phrases) describing its subject, style, colours and mood. "
        }
        if !known.isEmpty {
            text += "The library already uses these tags: \(known.joined(separator: ", ")). " +
                "When one of them means the same as a tag you would give, use it exactly as written " +
                "instead of a variant; ignore the ones that don't fit, and add new tags where needed. "
        }
        return text + "Return ONLY the tags as a comma-separated list — no numbering, no explanation."
    }

    /// The most used tags of the asset's library.
    private static func tagsInUse(near asset: AssetItem, limit: Int = 60) -> [String] {
        guard let context = asset.modelContext else { return [] }
        let libraryID = asset.libraryID
        var request = FetchDescriptor<AssetItem>(predicate: #Predicate { $0.libraryID == libraryID && !$0.isTrash })
        request.propertiesToFetch = [\.tags]
        var counts: [String: Int] = [:]
        for item in (try? context.fetch(request)) ?? [] { for tag in item.tags { counts[tag, default: 0] += 1 } }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key)
    }

    /// Writes an image-generation prompt that would recreate the image.
    static func describePrompt(for asset: AssetItem) async throws -> String {
        #if DEBUG
        if DebugSeed.fakesAI {
            try await Task.sleep(for: .seconds(4))
            return "A described picture, soft light, calm colors, wide framing"
        }
        #endif
        guard let cfg = resolveDefault() else { throw AIError.notConnected }
        guard !asset.relativeFilePath.isEmpty else { throw AIError.badResponse }
        let src = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
        guard FileManager.default.fileExists(atPath: src.path) else { throw AIError.badResponse }

        let instruction = "Write a single image-generation prompt (40 to 80 words) that would recreate " +
            "this image: subject, composition, style, lighting, colours and mood. " +
            "Return ONLY the prompt text — no preamble, no quotes, no lists."
        let text = try await visionChat(cfg: cfg, instruction: instruction,
                                        images: [(src, mimeType(for: asset.relativeFilePath))])
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
        guard !prompt.isEmpty else { throw AIError.badResponse }
        return prompt
    }

    /// One-shot "look at these images" call. Each provider has its own way of
    /// attaching images to a chat request; the text reply is parsed the same way
    /// as `chat(…)`. Requires the chosen model to support vision.
    static func visionChat(cfg: ResolvedProvider, instruction: String,
                                   images: [(url: URL, mime: String)],
                                   maxTokens: Int = 300, timeout: TimeInterval = 60) async throws -> String {
        // Claude Code reads the files itself; every HTTP provider gets base64.
        if cfg.provider.kind == .claudeCode {
            return try await ClaudeCodeRunner.ask(prompt: instruction, system: nil, model: cfg.model,
                                                  images: images.map(\.url), timeout: max(90, timeout))
        }
        var encoded: [(b64: String, mime: String)] = []
        for image in images {
            guard let data = try? Data(contentsOf: image.url) else { throw AIError.badResponse }
            encoded.append((data.base64EncodedString(), image.mime))
        }

        let url: URL
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body: [String: Any]

        switch cfg.provider.kind {
        case .openAICompatible:
            url = try makeURL("\(cfg.baseURL)/chat/completions")
            headers["Authorization"] = "Bearer \(cfg.key)"
            let parts: [[String: Any]] = [["type": "text", "text": instruction]] + encoded.map {
                ["type": "image_url", "image_url": ["url": "data:\($0.mime);base64,\($0.b64)"]]
            }
            body = ["model": cfg.model, "messages": [["role": "user", "content": parts]]]
        case .anthropic:
            url = try makeURL("\(cfg.baseURL)/v1/messages")
            headers["x-api-key"] = cfg.key
            headers["anthropic-version"] = "2023-06-01"
            let parts: [[String: Any]] = encoded.map {
                ["type": "image", "source": ["type": "base64", "media_type": $0.mime, "data": $0.b64]]
            } + [["type": "text", "text": instruction]]
            body = ["model": cfg.model, "max_tokens": maxTokens,
                    "messages": [["role": "user", "content": parts]]]
        case .gemini:
            url = try makeURL("\(cfg.baseURL)/models/\(cfg.model):generateContent?key=\(cfg.key)")
            let parts: [[String: Any]] = [["text": instruction]] + encoded.map {
                ["inline_data": ["mime_type": $0.mime, "data": $0.b64]]
            }
            body = ["contents": [["parts": parts]]]
        case .ollama:
            url = try makeURL("\(cfg.baseURL)/api/chat")
            body = ["model": cfg.model, "stream": false, "messages": [[
                "role": "user", "content": instruction, "images": encoded.map(\.b64)
            ]]]
        case .claudeCode:
            throw AIError.badResponse // handled above
        }

        let data = try await post(url, headers: headers, body: body, timeout: timeout)
        guard let text = parseChatText(data, kind: cfg.provider.kind), !text.isEmpty else {
            throw AIError.badResponse
        }
        return text
    }

    /// Turn a model's free-form reply into clean tags: split on commas/newlines,
    /// strip bullets/numbering/quotes, keep short (≤3-word) lowercase entries.
    private static func parseTags(_ text: String) -> [String] {
        var tags: [String] = []
        for piece in text.components(separatedBy: CharacterSet(charactersIn: ",\n")) {
            var t = piece.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            t = t.trimmingCharacters(in: CharacterSet(charactersIn: "•-*0123456789.\"'[]()# "))
            guard !t.isEmpty, t.count <= 30, t.split(separator: " ").count <= 3 else { continue }
            if !tags.contains(t) { tags.append(t) }
            if tags.count >= 6 { break }
        }
        return tags
    }

    // MARK: - Networking

    private static func post(_ url: URL, headers: [String: String], body: [String: Any], timeout: TimeInterval) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIError.http("No response") }
        guard http.statusCode == 200 else {
            throw AIError.http(errorMessage(from: data) ?? "HTTP \(http.statusCode)")
        }
        return data
    }

    // MARK: - Parsing helpers

    private static func json(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func parseChatText(_ data: Data, kind: ProviderKind) -> String? {
        guard let root = json(data) else { return nil }
        switch kind {
        case .openAICompatible:
            let msg = (root["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
            return msg?["content"] as? String
        case .anthropic:
            let blocks = root["content"] as? [[String: Any]]
            return blocks?.compactMap { $0["text"] as? String }.joined()
        case .gemini:
            let parts = ((root["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
            return parts?.compactMap { $0["text"] as? String }.joined()
        case .ollama:
            return (root["message"] as? [String: Any])?["content"] as? String
        case .claudeCode:
            return nil
        }
    }

    /// Pulls a human-readable error out of a provider error body.
    private static func errorMessage(from data: Data) -> String? {
        guard let root = json(data) else { return nil }
        if let err = root["error"] as? [String: Any], let msg = err["message"] as? String { return msg }
        if let msg = root["error"] as? String { return msg }              // Ollama
        if let msg = root["message"] as? String { return msg }
        return nil
    }

    private static func mimeType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "gif":         return "image/gif"
        case "webp":        return "image/webp"
        default:            return "image/png"
        }
    }

    private static func trimSlash(_ s: String) -> String { s.hasSuffix("/") ? String(s.dropLast()) : s }

    private static func makeURL(_ s: String) throws -> URL {
        guard let url = URL(string: s) else { throw AIError.http("Bad URL") }
        return url
    }
}
