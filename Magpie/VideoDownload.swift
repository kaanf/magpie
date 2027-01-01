//
//  VideoDownload.swift
//  Magpie
//
//  Gets a video from a web page for the Safari extension. Either it is one file,
//  or a stream (HLS): a playlist of small pieces. The pieces of the best version are
//  downloaded and joined into one MP4 without compressing them again.
//  Protected (encrypted) and live streams are refused.
//

import AVFoundation
import Foundation

nonisolated enum VideoDownloadError: LocalizedError {
    case notFound, protected, live, unsupported, tooLarge, failed

    var errorDescription: String? {
        switch self {
        case .notFound: "Play the video for a moment, then try again"
        case .protected: "This video is protected and can't be saved"
        case .live: "Live videos can't be saved"
        case .unsupported: "This video format isn't supported"
        case .tooLarge: "This video is too large to save"
        case .failed: "The video could not be downloaded"
        }
    }
}

nonisolated struct VideoDownload: Sendable {
    /// Everything the page loaded that could be this video: files and playlists.
    let sources: [URL]
    /// How long the video on the page is. Tells its playlist from the others on the page.
    let duration: Double?
    let referer: String?
    let onProgress: @Sendable (Double) -> Void

    private static let maxBytes = 2 * 1024 * 1024 * 1024
    private static let parallel = 6

    /// The finished file, inside `folder`.
    func run(in folder: URL) async throws -> URL {
        var streams: [Stream] = []
        var problem: Error?
        for source in sources.prefix(12) {
            do {
                if source.pathExtension.lowercased() == "m3u8" {
                    let stream = try await stream(at: source)
                    if fits(stream.duration) { streams.append(stream) }
                } else {
                    return try await file(at: source, in: folder)
                }
            } catch {
                try Task.checkCancellation()
                problem = error
            }
        }
        // The playlist with all versions wins over the one of a single version.
        guard let best = streams.max(by: { $0.pixels < $1.pixels }) else { throw problem ?? VideoDownloadError.notFound }
        return try await join(best, in: folder)
    }

    private func fits(_ found: Double) -> Bool {
        guard let duration, duration > 0 else { return true }
        return abs(found - duration) <= max(1.5, duration * 0.03)
    }

    // MARK: - Network

    private func request(_ url: URL) throws -> URLRequest {
        guard url.scheme == "https" || url.scheme == "http" else { throw VideoDownloadError.failed }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
        return request
    }

    private static func isFine(_ response: URLResponse) -> Bool {
        (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func data(_ url: URL, range: Range<Int>? = nil) async throws -> Data {
        var request = try request(url)
        if let range { request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range") }
        for attempt in 0..<3 {
            try Task.checkCancellation()
            if attempt > 0 { try await Task.sleep(for: .milliseconds(500 * attempt)) }
            guard let (data, response) = try? await URLSession.shared.data(for: request), Self.isFine(response) else { continue }
            // A server that ignores ranges sends the whole file.
            if let range, data.count > range.count {
                guard data.count >= range.upperBound else { throw VideoDownloadError.failed }
                return data.subdata(in: range)
            }
            return data
        }
        try Task.checkCancellation()
        throw VideoDownloadError.failed
    }

    private func file(at url: URL, in folder: URL) async throws -> URL {
        let (loaded, response) = try await URLSession.shared.download(for: try request(url), delegate: ProgressReader(onProgress))
        defer { try? FileManager.default.removeItem(at: loaded) }
        guard Self.isFine(response) else { throw VideoDownloadError.failed }
        let type = (response.mimeType ?? "").lowercased()
        let known = ["mp4", "mov", "m4v"]
        let ext: String
        if type.contains("quicktime") { ext = "mov" }
        else if type.contains("mp4") || type.contains("m4v") { ext = "mp4" }
        else if type.hasPrefix("video/") || type.hasPrefix("text/") { throw VideoDownloadError.unsupported }
        else if known.contains(url.pathExtension.lowercased()) { ext = url.pathExtension.lowercased() }
        else { throw VideoDownloadError.unsupported }

        let output = folder.appendingPathComponent("video.\(ext)")
        try FileManager.default.moveItem(at: loaded, to: output)
        return output
    }

    private static func newFile(_ url: URL) throws -> FileHandle {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try FileHandle(forWritingTo: url)
    }

    // MARK: - Playlists

    struct Piece: Sendable {
        let url: URL
        var range: Range<Int>?
    }

    /// Pieces that belong together: one file once they are put in a row.
    struct Run: Sendable {
        var start: Piece?
        var pieces: [Piece] = []
        var duration = 0.0
    }

    struct Playlist: Sendable {
        var runs: [Run] = []
        var duration = 0.0
    }

    struct Stream: Sendable {
        let video: Playlist
        let audio: Playlist?
        let pixels: Int
        var duration: Double { video.duration }
    }

    private func text(_ url: URL) async throws -> [String] {
        let text = String(decoding: try await data(url), as: UTF8.self)
        guard text.hasPrefix("#EXTM3U") else { throw VideoDownloadError.failed }
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func stream(at url: URL) async throws -> Stream {
        let lines = try await text(url)
        guard lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF:") }) else {
            return Stream(video: try Self.playlist(lines, at: url), audio: nil, pixels: 0)
        }

        struct Version { let url: URL; let pixels: Int; let bandwidth: Int; let audio: String?; let plays: Bool; let isAAC: Bool }
        var versions: [Version] = []
        var sounds: [(group: String, url: URL?, isDefault: Bool)] = []
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("#EXT-X-MEDIA:") {
                let a = Self.attributes(line)
                guard a["TYPE"] == "AUDIO", let group = a["GROUP-ID"] else { continue }
                sounds.append((group, a["URI"].flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }, a["DEFAULT"] == "YES"))
            } else if line.hasPrefix("#EXT-X-STREAM-INF:"),
                      let address = lines[(index + 1)...].first(where: { !$0.hasPrefix("#") }),
                      let target = URL(string: address, relativeTo: url)?.absoluteURL {
                let a = Self.attributes(line)
                let size = (a["RESOLUTION"] ?? "").split(separator: "x").compactMap { Int($0) }
                let codecs = (a["CODECS"] ?? "").lowercased()
                // AV1 and VP9 don't play on every Mac.
                versions.append(Version(url: target, pixels: size.count == 2 ? size[0] * size[1] : 0,
                                        bandwidth: Int(a["BANDWIDTH"] ?? "") ?? 0, audio: a["AUDIO"],
                                        plays: !codecs.contains("av01") && !codecs.contains("vp09"),
                                        isAAC: codecs.contains("mp4a")))
            }
        }
        guard let best = versions.max(by: {
            // Surround sound (AC-3) is silent in most other apps.
            ($0.plays ? 1 : 0, $0.pixels, $0.isAAC ? 1 : 0, $0.bandwidth) < ($1.plays ? 1 : 0, $1.pixels, $1.isAAC ? 1 : 0, $1.bandwidth)
        }) else { throw VideoDownloadError.failed }

        // Without an address the sound is in the video pieces already.
        let group = sounds.filter { $0.group == best.audio }
        let sound = (group.first(where: \.isDefault) ?? group.first)?.url
        let video = try Self.playlist(try await text(best.url), at: best.url)
        var audio: Playlist?
        if let sound { audio = try Self.playlist(try await text(sound), at: sound) }
        return Stream(video: video, audio: audio, pixels: max(best.pixels, 1))
    }

    /// `KEY=value,KEY="a, b"` after the first colon.
    static func attributes(_ line: String) -> [String: String] {
        var out: [String: String] = [:]
        let body = line.drop { $0 != ":" }.dropFirst()
        for match in body.matches(of: /([A-Z0-9-]+)=(?:"([^"]*)"|([^,]*))/) {
            out[String(match.1)] = String(match.2 ?? match.3 ?? "")
        }
        return out
    }

    static func playlist(_ lines: [String], at url: URL) throws -> Playlist {
        guard lines.contains("#EXT-X-ENDLIST") || lines.contains("#EXT-X-PLAYLIST-TYPE:VOD") else { throw VideoDownloadError.live }
        var list = Playlist()
        var run = Run()
        var range: String?
        var end = 0 // where the last range stopped

        func piece(_ address: String, _ range: String?) throws -> Piece {
            guard let target = URL(string: address, relativeTo: url)?.absoluteURL else { throw VideoDownloadError.failed }
            guard let range else { return Piece(url: target) }
            let numbers = range.split(separator: "@").compactMap { Int($0) }
            guard let length = numbers.first, length > 0 else { throw VideoDownloadError.failed }
            let from = numbers.count > 1 ? numbers[1] : end
            guard from >= 0, length <= maxBytes, from <= Int.max - length else { throw VideoDownloadError.failed }
            return Piece(url: target, range: from..<(from + length))
        }
        func closeRun(start: Piece?) {
            if !run.pieces.isEmpty { list.runs.append(run) }
            run = Run(start: start)
        }

        for line in lines {
            if line.hasPrefix("#EXT-X-KEY:") || line.hasPrefix("#EXT-X-SESSION-KEY:") {
                guard attributes(line)["METHOD"] == "NONE" else { throw VideoDownloadError.protected }
            } else if line.hasPrefix("#EXT-X-MAP:") {
                let a = attributes(line)
                closeRun(start: try piece(a["URI"] ?? "", a["BYTERANGE"]))
            } else if line == "#EXT-X-DISCONTINUITY" {
                closeRun(start: run.start)
            } else if line.hasPrefix("#EXTINF:") {
                let seconds = Double(line.dropFirst(8).prefix { $0 != "," }) ?? 0
                list.duration += seconds
                run.duration += seconds
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                range = String(line.dropFirst(17))
            } else if !line.hasPrefix("#") {
                let next = try piece(line, range)
                end = next.range?.upperBound ?? 0
                range = nil
                run.pieces.append(next)
            }
        }
        closeRun(start: nil)
        guard !list.runs.isEmpty else { throw VideoDownloadError.failed }
        return list
    }

    // MARK: - Joining

    private func join(_ stream: Stream, in folder: URL) async throws -> URL {
        let lists = [stream.video, stream.audio].compactMap { $0 }
        let total = lists.flatMap(\.runs).reduce(0) { $0 + $1.pieces.count }
        var done = 0
        var bytes = 0

        let movie = AVMutableComposition()
        var assets: [AVURLAsset] = [] // the composition reads them until it is written
        for (listIndex, list) in lists.enumerated() {
            let isSound = listIndex == 1
            let picture = isSound ? nil : movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            let sound = isSound || stream.audio == nil ? movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
            var cursor = CMTime.zero

            for (runIndex, run) in list.runs.enumerated() {
                let part = folder.appendingPathComponent("part-\(listIndex)-\(runIndex).\(run.start == nil ? "ts" : "mp4")")
                let handle = try Self.newFile(part)
                defer { try? handle.close() }
                if let start = run.start { try handle.write(contentsOf: try await data(start.url, range: start.range)) }
                for first in stride(from: 0, to: run.pieces.count, by: Self.parallel) {
                    let batch = Array(run.pieces[first..<min(first + Self.parallel, run.pieces.count)])
                    let loaded = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                        for (i, piece) in batch.enumerated() {
                            group.addTask { (i, try await data(piece.url, range: piece.range)) }
                        }
                        var out = [Data](repeating: Data(), count: batch.count)
                        for try await (i, data) in group { out[i] = data }
                        return out
                    }
                    for data in loaded {
                        bytes += data.count
                        try handle.write(contentsOf: data)
                    }
                    guard bytes <= Self.maxBytes else { throw VideoDownloadError.tooLarge }
                    done += batch.count
                    onProgress(Double(done) / Double(total) * 0.95)
                }
                try handle.synchronize()

                let asset = AVURLAsset(url: part, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                assets.append(asset)
                var length = CMTime.zero
                // Picture and sound of one part may start a moment apart; keep that.
                var ranges: [(AVMutableCompositionTrack, AVAssetTrack, CMTimeRange)] = []
                if let picture, let track = try await asset.loadTracks(withMediaType: .video).first {
                    if runIndex == 0 { picture.preferredTransform = try await track.load(.preferredTransform) }
                    ranges.append((picture, track, try await track.load(.timeRange)))
                }
                if let sound, let track = try await asset.loadTracks(withMediaType: .audio).first {
                    ranges.append((sound, track, try await track.load(.timeRange)))
                }
                guard let begin = ranges.map(\.2.start).min() else { throw VideoDownloadError.unsupported }
                for (target, track, whole) in ranges {
                    var range = whole
                    // X's files give the last frame the length of the whole video: it would stand still that long.
                    if run.duration > 0, range.duration.seconds > run.duration + 0.5 {
                        range.duration = CMTime(seconds: run.duration, preferredTimescale: 90_000)
                    }
                    let at = cursor + (range.start - begin)
                    try target.insertTimeRange(range, of: track, at: at)
                    length = max(length, at + range.duration - cursor)
                }
                cursor = cursor + length
            }
        }

        for track in movie.tracks where track.segments.isEmpty { movie.removeTrack(track) }
        guard movie.tracks.contains(where: { $0.mediaType == .video }),
              let export = AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetPassthrough)
        else { throw VideoDownloadError.unsupported }
        export.shouldOptimizeForNetworkUse = true
        let output = folder.appendingPathComponent("video.mp4")
        try await export.export(to: output, as: .mp4)
        withExtendedLifetime(assets) {}
        return output
    }
}

/// Passes on how much of a file has arrived.
nonisolated private final class ProgressReader: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation? // written once, before the download starts

    init(_ onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [onProgress] progress, _ in
            onProgress(progress.fractionCompleted)
        }
    }
}
