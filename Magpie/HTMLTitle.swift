//
//  HTMLTitle.swift
//  Magpie
//
//  Reads a page's <title> and decodes HTML entities ("&amp;" → "&",
//  "&#39;" → "'"), so saved web links get readable names.
//

import Foundation
import SwiftData

enum HTMLTitle {
    /// The decoded, trimmed text of the first <title> element, or nil.
    nonisolated static func extract(from html: String) -> String? {
        guard let open = html.range(of: "<title[^>]*>", options: [.regularExpression, .caseInsensitive]),
              let close = html.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<html.endIndex)
        else { return nil }
        let raw = String(html[open.upperBound..<close.lowerBound])
        let title = decodeEntities(raw)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return title.isEmpty ? nil : title
    }

    /// Decodes named (common) and numeric HTML entities.
    nonisolated static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
            "ndash": "–", "mdash": "—", "hellip": "…", "middot": "·", "bull": "•",
            "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»",
            "copy": "©", "reg": "®", "trade": "™", "times": "×", "euro": "€",
        ]
        var result = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(12).firstIndex(of: ";") {
                let name = String(after[..<semi])
                var decoded: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if name.hasPrefix("#") {
                    decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    decoded = named[name.lowercased()]
                }
                if let decoded {
                    result += decoded
                    rest = after[after.index(after: semi)...]
                    continue
                }
            }
            result += "&"
            rest = after
        }
        result += rest
        return result
    }

    /// One-off repair for web links saved before titles were decoded.
    @MainActor
    static func repairStoredTitles(in context: ModelContext) {
        let key = "didDecodeWebLinkTitles"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let descriptor = FetchDescriptor<AssetItem>(predicate: #Predicate { $0.typeRaw == "webLink" })
        for asset in (try? context.fetch(descriptor)) ?? [] where asset.title.contains("&") {
            let fixed = decodeEntities(asset.title)
            if fixed != asset.title { asset.title = fixed }
        }
        try? context.save()
        UserDefaults.standard.set(true, forKey: key)
    }
}
