//
//  InspectorModel.swift
//  Magpie
//
//  What the inspector has to work out about the open asset (colors, file size)
//  and its AI actions, so `InspectorView` only lays things out.
//

import AppKit
import SwiftData

@MainActor
@Observable
final class InspectorModel {
    private(set) var colorHexes: [String] = []
    private(set) var fileSize: String?
    /// The asset AI is writing a prompt for; may no longer be the open one.
    private(set) var describingID: UUID?
    private(set) var isTagging = false
    /// Error of the last description, shown under the prompt.
    private(set) var message: String?
    /// Providers that can be used right now (see `refreshProviders`).
    private(set) var canDescribe = false
    private(set) var imageProviders: [AIProvider] = []
    var isConnected: Bool { canDescribe || !imageProviders.isEmpty }

    /// The prompt a description replaced.
    private var replaced: (id: UUID, prompt: String)?

    @ObservationIgnored private var asset: AssetItem?
    @ObservationIgnored private var describing: Task<Void, Never>?

    static let colorCount = 8

    func load(_ asset: AssetItem) {
        self.asset = asset
        message = nil
        replaced = nil
        loadColors(of: asset)
        loadFileSize(of: asset)
    }

    // MARK: - Facts

    private func loadFileSize(of asset: AssetItem) {
        fileSize = nil
        guard !asset.relativeFilePath.isEmpty else { return }
        let path = FileManagerHelper.absolutePath(for: asset.relativeFilePath).path
        Task {
            let bytes = await Task.detached(priority: .utility) {
                (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
            }.value
            guard let bytes, self.asset === asset else { return }
            fileSize = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    private func loadColors(of asset: AssetItem) {
        colorHexes = asset.dominantColorsHex ?? []
        guard colorHexes.isEmpty, !asset.relativeFilePath.isEmpty else { return }
        Task {
            // A small thumbnail is enough to find the colors.
            let image = await ImageCache.shared.thumbnail(for: asset.relativeFilePath, maxSize: 200)
            guard self.asset === asset,
                  let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let count = Self.colorCount
            let hexes = await Task.detached(priority: .userInitiated) {
                DominantColorExtractor.extractHexes(from: picture, count: count)
            }.value
            asset.dominantColorsHex = hexes
            if self.asset === asset { colorHexes = hexes }
        }
    }

    // MARK: - AI

    /// Which providers are set up. Not on every page: it asks the Keychain.
    func refreshProviders() {
        canDescribe = AIClient.canChat
        imageProviders = AIClient.imageProviders
    }

    static func openAISettings() {
        NotificationCenter.default.post(name: .magpieOpenSettings, object: SettingsTab.providers)
    }

    /// Asks the default provider to describe the image as a prompt.
    func describe() {
        guard let asset, describingID == nil else { return }
        describingID = asset.id
        message = nil
        replaced = nil
        describing = Task {
            let result: Result<String, Error>
            do { result = .success(try await AIClient.describePrompt(for: asset)) } catch { result = .failure(error) }
            // Stopped: another description may already be running.
            guard !Task.isCancelled else { return }
            describingID = nil
            let isOpen = self.asset === asset
            switch result {
            case .success(let prompt):
                if isOpen { replaced = (asset.id, asset.prompt) }
                if asset.modelContext != nil { asset.prompt = prompt }
            case .failure(let error):
                if isOpen { message = error.localizedDescription }
            }
        }
    }

    func stopDescribing() {
        describing?.cancel()
        describingID = nil
    }

    func canUndoDescription(of asset: AssetItem) -> Bool { replaced?.id == asset.id }

    func undoDescription() {
        guard let asset, let replaced, replaced.id == asset.id else { return }
        asset.prompt = replaced.prompt
        self.replaced = nil
    }

    /// The prompt is edited by hand: going back would lose that.
    func forgetDescription() { replaced = nil }

    func forgetMessage() { message = nil }

    /// A vision model looks at the picture or video; words from the name and the prompt
    /// stand in when there is no provider, it fails, or there is nothing to look at.
    func suggestTags() {
        guard let asset, !isTagging else { return }
        let isAllowed = UserDefaults.standard.object(forKey: AIFeatures.autoTagKey) as? Bool ?? true
        guard asset.canBeTaggedByAI, isAllowed, !asset.relativeFilePath.isEmpty else {
            asset.addTags(asset.tagsFromWords())
            return
        }
        isTagging = true
        Task {
            defer { isTagging = false }
            let tags = try? await AIClient.suggestTags(for: asset)
            asset.addTags(tags ?? asset.tagsFromWords())
        }
    }
}

extension AssetItem {
    /// Something AI can look at.
    var isPicture: Bool { assetType == .image || assetType == .gif }

    /// Videos too: a few of their frames are looked at.
    var canBeTaggedByAI: Bool { isPicture || assetType == .video }

    func addTags(_ new: [String]) {
        for tag in new where !tags.contains(tag) { tags.append(tag) }
    }

    /// Up to three telling words of the name and the prompt that aren't tags yet.
    fileprivate func tagsFromWords() -> [String] {
        let stopWords: Set<String> = ["with", "from", "this", "that", "into", "have", "modern", "image", "untitled", "copy"]
        var words: [String] = []
        for word in "\(title) \(prompt)".lowercased().components(separatedBy: .alphanumerics.inverted)
        where word.count > 3 && !stopWords.contains(word) && Int(word) == nil
            && !tags.contains(word) && !words.contains(word) {
            words.append(word)
            if words.count == 3 { break }
        }
        return words
    }
}
