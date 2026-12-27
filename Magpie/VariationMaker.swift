//
//  VariationMaker.swift
//  Magpie
//
//  Makes AI variations of a picture and saves them next to it. Lives with the
//  window, not with the viewer: the work goes on while other pictures are looked
//  at, and the inspector shows it again on return.
//  (Design: Cape → "Redesign flow" → 11.2–11.4)
//

import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// What the popover asks for.
struct VariationRequest {
    enum Strength: String, CaseIterable {
        case subtle, medium, strong

        var title: String { rawValue.capitalized }

        fileprivate var instruction: String {
            switch self {
            case .subtle: "Keep the subject, composition, framing and style. Change only what is asked for, or small details."
            case .medium: "Keep the subject and the style, but vary the composition and the details."
            case .strong: "Use the image as inspiration only: reinterpret its composition, light and colors freely. The subject stays recognizable."
            }
        }
    }

    /// In the user's words; may be empty.
    var change: String
    var strength: Strength
    var count: Int
    var provider: AIProvider

    static let counts = [1, 2, 4]

    fileprivate func instruction(describedBy prompt: String) -> String {
        var lines = ["Create a new variation of this image.", strength.instruction]
        if !change.isEmpty { lines.append("Requested change: \(change)") }
        if !prompt.isEmpty { lines.append("Description of the original: \(prompt)") }
        lines.append("Return only the image.")
        return lines.joined(separator: "\n")
    }

    /// The prompt saved with a variation: what changed, then the original's.
    fileprivate func prompt(from original: String) -> String {
        guard !change.isEmpty else { return original }
        guard !original.isEmpty else { return change }
        let isSentence = change.last.map { ".!?…".contains($0) } ?? false
        return "\(change)\(isSentence ? "" : ".") \(original)"
    }
}

@MainActor
@Observable
final class VariationMaker {
    struct Job {
        let count: Int
        var finished = 0
    }

    /// Running work and the last error, by `AssetItem.familyID`.
    private(set) var jobs: [UUID: Job] = [:]
    private(set) var errors: [UUID: String] = [:]

    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Gets the picture they were made from and the new ones, all together.
    @ObservationIgnored var onSaved: ((_ original: AssetItem, _ variations: [AssetItem]) -> Void)?

    func clearError(of asset: AssetItem) { errors[asset.familyID] = nil }

    func stop(_ asset: AssetItem) { tasks[asset.familyID]?.cancel() }

    func make(_ request: VariationRequest, of asset: AssetItem, into context: ModelContext) {
        let family = asset.familyID
        guard jobs[family] == nil else { return }
        errors[family] = nil
        jobs[family] = Job(count: request.count)
        // Taken now: the picture can be edited or deleted meanwhile.
        let pattern = Pattern(asset: asset, prompt: request.prompt(from: asset.prompt))
        let description = asset.prompt.isEmpty ? asset.title : asset.prompt
        let instruction = request.instruction(describedBy: description)

        tasks[family] = Task {
            var saved: [AssetItem] = []
            do {
                let source = try await Self.sourceImage(at: asset.relativeFilePath)
                let runs = (0..<request.count).map { _ in
                    Task { try await AIClient.makeVariation(of: source, instruction: instruction, provider: request.provider) }
                }
                try await withTaskCancellationHandler {
                    var failure: Error?
                    for run in runs {
                        do {
                            let data = try await run.value
                            try Task.checkCancellation()
                            guard let path = await FileManagerHelper.saveImageDataAsync(
                                data, baseName: pattern.title, ext: Self.fileExtension(of: data)) else { throw AIError.badResponse }
                            let size = await FileManagerHelper.imageDimensions(relativePath: path)
                            let variation = pattern.asset(path: path, size: size)
                            context.insert(variation)
                            ColorIndexer.shared.ensureColors(for: variation)
                            saved.append(variation)
                        } catch {
                            failure = error
                        }
                        jobs[family]?.finished += 1
                    }
                    if let failure { throw failure }
                } onCancel: {
                    runs.forEach { $0.cancel() }
                }
            } catch {
                // Stopping is not an error; what was finished stays.
                if !Task.isCancelled { errors[family] = error.localizedDescription }
            }
            jobs[family] = nil
            tasks[family] = nil
            if !saved.isEmpty { onSaved?(asset, saved) }
        }
    }

    /// What every variation takes over from its original.
    private struct Pattern {
        let title: String
        let prompt: String
        let collections: [String]
        let tags: [String]
        let library: UUID?
        let family: UUID

        init(asset: AssetItem, prompt: String) {
            title = asset.title.isEmpty ? "Variation"
                : asset.variationOf == nil ? "\(asset.title) variation" : asset.title
            self.prompt = prompt
            collections = asset.collectionNames
            tags = asset.tags
            library = asset.libraryID
            family = asset.familyID
        }

        func asset(path: String, size: (width: Double, height: Double)?) -> AssetItem {
            let asset = AssetItem(
                title: title, relativeFilePath: path, prompt: prompt,
                imageWidth: size?.width ?? 0, imageHeight: size?.height ?? 0,
                typeRaw: AssetType.image.rawValue, collectionNames: collections, libraryID: library, tags: tags
            )
            asset.addTags(["variation"])
            asset.variationOf = family
            return asset
        }
    }

    /// The picture as a PNG small enough to send. Any format the app opens
    /// works, also those the providers don't take (HEIC, TIFF, a GIF's frame).
    private static func sourceImage(at path: String) async throws -> Data {
        let url = FileManagerHelper.absolutePath(for: path)
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1536,
                  ] as CFDictionary) else { return nil }
            let data = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(writer, image, nil)
            return CGImageDestinationFinalize(writer) ? data as Data : nil
        }.value
        guard let data else { throw AIError.badResponse }
        return data
    }

    private static func fileExtension(of data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return "png" }
        return UTType(type)?.preferredFilenameExtension ?? "png"
    }
}

extension AssetItem {
    /// The same for a picture and all its variations: the original's id.
    var familyID: UUID { variationOf ?? id }
}
