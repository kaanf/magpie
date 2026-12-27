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
    private(set) var isDescribing = false
    private(set) var isGenerating = false
    private(set) var isTagging = false
    /// Result or error of the last AI action, shown above the main button.
    private(set) var message: String?

    @ObservationIgnored private var asset: AssetItem?
    @ObservationIgnored private var messageID = 0

    static let colorCount = 8

    func load(_ asset: AssetItem) {
        self.asset = asset
        message = nil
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

    /// Asks the default provider to describe the image as a prompt.
    func describe() {
        guard let asset, !isDescribing else { return }
        isDescribing = true
        message = nil
        Task {
            defer { isDescribing = false }
            do {
                asset.prompt = try await AIClient.describePrompt(for: asset)
            } catch {
                show(error)
            }
        }
    }

    /// A vision model looks at the image; words from the name and the prompt
    /// stand in when there is no provider, it fails, or this isn't an image.
    func suggestTags() {
        guard let asset, !isTagging else { return }
        let isAllowed = UserDefaults.standard.object(forKey: AIFeatures.autoTagKey) as? Bool ?? true
        guard asset.isPicture, isAllowed, !asset.relativeFilePath.isEmpty else {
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

    /// One AI variation of the image, saved next to it (same collections and
    /// prompt, tagged "variation").
    func generateVariation(into context: ModelContext) {
        guard let asset, !isGenerating else { return }
        isGenerating = true
        message = nil
        Task {
            defer { isGenerating = false }
            do {
                let data = try await AIClient.generateVariation(of: asset)
                guard let image = NSImage(data: data) else { throw AIError.badResponse }
                let title = asset.title.isEmpty ? "Variation" : "\(asset.title) variation"
                guard let path = await FileManagerHelper.saveImageDataAsync(
                    image.pngData() ?? data, baseName: title, ext: "png") else { throw AIError.badResponse }
                let size = image.pixelSize
                let variation = AssetItem(
                    title: title,
                    relativeFilePath: path,
                    prompt: asset.prompt,
                    imageWidth: size.width,
                    imageHeight: size.height,
                    typeRaw: AssetType.image.rawValue,
                    collectionNames: asset.collectionNames,
                    tags: asset.tags
                )
                variation.addTags(["variation"])
                context.insert(variation)
                ColorIndexer.shared.ensureColors(for: variation)
                show("Variation added to your library")
            } catch {
                show(error)
            }
        }
    }

    private func show(_ error: Error) {
        message = (error as? AIError)?.errorDescription ?? error.localizedDescription
    }

    /// Good news goes away by itself; errors stay until the next action.
    private func show(_ text: String) {
        message = text
        messageID += 1
        let id = messageID
        Task {
            try? await Task.sleep(for: .seconds(3))
            if id == messageID, message == text { message = nil }
        }
    }
}

extension AssetItem {
    /// Something AI can look at.
    var isPicture: Bool { assetType == .image || assetType == .gif }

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
