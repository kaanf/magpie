//
//  CutoutSession.swift
//  Magpie
//
//  "Remove background" of the open picture, from the button to the saved copy.
//  The viewer draws it (CutoutStage), the bottom menu steers it (CutoutMenu).
//  (Design: Cape → "Redesign flow" → 21.1–21.7)
//

import AppKit
import SwiftUI

@MainActor
@Observable
final class CutoutSession {
    enum Phase { case idle, working, result, touchUp }
    enum Tool: Hashable { case keep, erase }

    struct Saved {
        let source: AssetItem
        let path: String
        let size: CGSize
        let background: CutoutBackground
        /// The cutout that was opened to be edited; nil makes a new one.
        let edited: AssetItem?
    }

    private(set) var phase: Phase = .idle
    /// The cut picture stands over the original.
    private(set) var isRevealed = false
    private(set) var background: CutoutBackground = .transparent
    /// The fourth background: a color of the subject.
    private(set) var subjectColor: String?
    private(set) var tool: Tool = .erase
    private(set) var canUndo = false
    private(set) var isEmpty = false
    private(set) var isSaving = false
    /// While "Compare" is held.
    var isComparing = false
    /// 1…20
    var brush: Double = 9
    /// Vision found no subject: there is nothing to go back to yet.
    private(set) var foundNothing = false
    /// A saved cutout is being edited.
    private(set) var edited: AssetItem?

    @ObservationIgnored private(set) var asset: AssetItem?
    @ObservationIgnored private(set) var source: CutoutSource?
    @ObservationIgnored private(set) var mask: CutoutMask?
    /// The picture with clean edges for the present mask.
    @ObservationIgnored private(set) var picture: CGImage?
    @ObservationIgnored weak var stage: CutoutStageView?

    @ObservationIgnored private var original: AssetItem?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var cleaning: Task<Void, Never>?

    @ObservationIgnored var onSaved: ((Saved) -> Void)?
    @ObservationIgnored var onFailed: ((String) -> Void)?

    var isActive: Bool { phase != .idle }

    /// Diameter on screen.
    var brushDiameter: CGFloat { 8 + (brush - 1) * 5 }

    static func canStart(on asset: AssetItem?) -> Bool {
        guard let asset else { return false }
        return asset.assetType == .image && !asset.relativeFilePath.isEmpty && !asset.isTrash
    }

    /// The word above the menu.
    var hint: String? {
        if phase == .result, isComparing { return "Original" }
        guard phase == .touchUp else { return nil }
        if isEmpty { return foundNothing && !canUndo ? "No clear subject here. Brush over what to keep" : "Nothing left. Brush over what to keep" }
        return tool == .erase ? "Click a piece to erase all of it, or brush over a part"
            : "Click a piece to bring it back, or brush over a part"
    }

    // MARK: - Start and end

    /// `original`: the picture a saved cutout was made from, if it is still there.
    func start(on asset: AssetItem, original: AssetItem?) {
        guard !isActive, Self.canStart(on: asset) else { return }
        let stored = asset.cutoutBackground.map(CutoutBackground.init(stored:))
        self.asset = asset
        edited = stored == nil ? nil : asset
        self.original = stored == nil ? asset : original
        background = stored ?? .transparent
        change { phase = .working }
        task = Task {
            do {
                try await prepare(asset, isFrameKept: stored != .transparent)
            } catch is CancellationError {
            } catch {
                // Stopped meanwhile: that is no failure.
                guard !Task.isCancelled else { return }
                cancel()
                onFailed?("Couldn't remove the background")
            }
        }
    }

    private func prepare(_ asset: AssetItem, isFrameKept: Bool) async throws {
        let base = original?.relativeFilePath ?? asset.relativeFilePath
        guard let source = await CutoutEngine.load(FileManagerHelper.absolutePath(for: base)) else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        let subject = try await CutoutEngine.subject(of: source)
        var start = subject?.mask
        if edited != nil {
            if let saved = await CutoutEngine.savedMask(for: asset.relativeFilePath, source: source) {
                start = saved
            } else if original == nil, !isFrameKept {
                // Only the cutout itself is left: its transparency is the mask.
                start = await CutoutEngine.alphaMask(of: source)
            }
        }
        try Task.checkCancellation()

        let first = start ?? MaskPixels(width: source.maskWidth, height: source.maskHeight, bytes: Data(count: source.maskWidth * source.maskHeight))
        guard let mask = CutoutMask(first, found: subject?.mask, pieces: subject?.pieces ?? []) else { throw CocoaError(.featureUnsupported) }
        let picture = start == nil ? source.preview : await CutoutEngine.cleanedPreview(source, mask: first)
        let color = start == nil ? nil : await CutoutEngine.subjectColor(source, mask: first)
        // A new cutout only: `sweeps` is not known yet.
        let melt = start == nil || edited != nil || MotionPreference.isReduced ? nil : await CutoutEngine.meltPictures(source, mask: first)
        try Task.checkCancellation()

        self.melt = melt
        self.source = source
        self.mask = mask
        self.picture = picture ?? source.preview
        subjectColor = color
        if case .color(let hex) = background, background != .white, background != .black { subjectColor = hex }
        isEmpty = mask.isEmpty
        foundNothing = start == nil
        guard !foundNothing else {
            tool = .keep
            // In one step: a stage built before the brush is on misses the change,
            // and the faint original would not show.
            change {
                phase = .touchUp
                isRevealed = true
            }
            return
        }
        withAnimation(MagpieTheme.uiMotion) { isRevealed = true }
        // The background clears before the menu goes on; the last haze is hardly seen.
        if sweeps { try await Task.sleep(for: .seconds(CutoutMelt.duration * 0.86)) }
        self.melt = nil
        change { phase = .result }
    }

    /// What the moment the background goes is made of.
    private(set) var melt: CutoutMeltPictures?

    /// A new cutout clears the background with a sweep; an old one was cut already.
    var sweeps: Bool { edited == nil && !foundNothing && !MotionPreference.isReduced }

    func cancel() {
        task?.cancel()
        cleaning?.cancel()
        guard isActive else { return }
        change {
            phase = .idle
            isRevealed = false
            isComparing = false
            isSaving = false
            canUndo = false
        }
        asset = nil
        original = nil
        edited = nil
        source = nil
        mask = nil
        picture = nil
        melt = nil
        foundNothing = false
        subjectColor = nil
    }

    /// The menu stretches with its content.
    private func change(_ update: () -> Void) {
        withAnimation(MagpieTheme.stretchMotion, update)
    }

    // MARK: - Result

    func setBackground(_ new: CutoutBackground) {
        withAnimation(MagpieTheme.uiMotion) { background = new }
    }

    func save() {
        guard phase == .result, !isSaving, !isEmpty, let asset, let source, let mask else { return }
        isSaving = true
        isComparing = false
        let pixels = mask.pixels, background = background, edited = edited
        let origin = original ?? asset
        let name = asset.title.isEmpty ? "Cutout" : asset.title
        task = Task {
            let result = await CutoutEngine.export(source, mask: pixels, background: background)
            guard !Task.isCancelled else { return }
            guard let result,
                  let path = await FileManagerHelper.saveImageDataAsync(result.png, baseName: Self.fileName(name), ext: "png") else {
                isSaving = false
                onFailed?("Couldn't save the cutout")
                return
            }
            await CutoutEngine.saveMask(pixels, for: path)
            // In memory before the viewer turns to it.
            _ = await ImageCache.shared.fullImageAsync(for: path)
            guard !Task.isCancelled else {
                FileManagerHelper.deleteFile(relativePath: path)
                return
            }
            let saved = Saved(source: origin, path: path, size: CGSize(width: result.width, height: result.height),
                              background: background, edited: edited)
            cancel()
            onSaved?(saved)
        }
    }

    private static func fileName(_ title: String) -> String {
        String(title.map { "/:\\".contains($0) ? "-" : $0 }.prefix(80)) + " cutout"
    }

    // MARK: - Touch up

    func touchUp() {
        guard phase == .result, !isSaving else { return }
        change { phase = .touchUp }
    }

    func setTool(_ new: Tool) {
        withAnimation(MagpieTheme.uiMotion) { tool = new }
    }

    func done() {
        guard phase == .touchUp, !isEmpty else { return }
        if foundNothing { foundNothing = false }
        change { phase = .result }
        if subjectColor == nil, let source, let mask {
            let pixels = mask.pixels
            Task {
                let color = await CutoutEngine.subjectColor(source, mask: pixels)
                if self.mask === mask, subjectColor == nil { withAnimation(MagpieTheme.stretchMotion) { subjectColor = color } }
            }
        }
    }

    /// Points in mask pixels.
    func click(at point: CGPoint) {
        guard let mask, mask.hasPiece(at: point, keep: tool == .keep) else { return }
        mask.remember()
        mask.fill(at: point, keep: tool == .keep)
        maskChanged()
    }

    func beginStroke() {
        guard let mask else { return }
        cleaning?.cancel()
        mask.remember()
        // Clean edges end where the mask did: what comes back is the picture itself.
        if tool == .keep, let source { stage?.show(picture: source.preview) }
    }

    func stroke(from start: CGPoint, to end: CGPoint, diameter: CGFloat) {
        mask?.brush(from: start, to: end, diameter: diameter, keep: tool == .keep)
        stage?.showMask()
    }

    func endStroke() { maskChanged() }

    func undoStroke() {
        guard phase == .touchUp, let mask, mask.canUndo else { return }
        mask.undo()
        maskChanged()
    }

    private func maskChanged() {
        guard let mask, let source else { return }
        stage?.showMask()
        withAnimation(MagpieTheme.uiMotion) {
            canUndo = mask.canUndo
            isEmpty = mask.isEmpty
        }
        cleaning?.cancel()
        let pixels = mask.pixels
        cleaning = Task {
            let cleaned = await CutoutEngine.cleanedPreview(source, mask: pixels)
            guard !Task.isCancelled, let cleaned else { return }
            picture = cleaned
            stage?.show(picture: cleaned)
        }
    }

    // MARK: - Keyboard

    /// Returns true when the key was used. While cutting, the viewer's own keys
    /// (paging, closing) rest.
    func handleKey(_ event: NSEvent) -> Bool {
        guard isActive else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command, event.characters(byApplyingModifiers: .command)?.lowercased() == "z" {
            undoStroke()
            return true
        }
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 53: // Esc
            if phase == .touchUp, !isEmpty { done() } else { cancel() }
        case 36, 76: // Return, Enter
            if event.isARepeat { break }
            if phase == .touchUp { done() } else { save() }
        case 123, 124: break // paging
        default: return false
        }
        return true
    }
}
