//
//  EmojiPanel.swift
//  Magpie
//
//  Picks a collection's emoji. Magpie's own and not the Mac's emoji window:
//  that one belongs to another process, came up without a transition and at
//  times handed the emoji over 0.6 s late (measured).
//

import CoreText
import SwiftUI

struct EmojiPanel: View {
    let onPick: (String) -> Void
    let onClose: () -> Void

    nonisolated static let columns = 9
    nonisolated static let cell = CGSize(width: 36, height: 36)
    static let width = CGFloat(columns) * cell.width + 16
    private static let height: CGFloat = 340

    @State private var catalog = EmojiCatalog.shared
    /// As they were on opening: they must not move under the pointer.
    @State private var recents: [Emoji] = []
    @State private var query = ""
    /// Everything there is, or what was found.
    @State private var rows: [EmojiRow] = []
    /// Place among the emojis on show, moved by the arrow keys.
    @State private var highlighted: Int?
    /// The group being scrolled through.
    @State private var currentGroup: EmojiGroup?
    /// Asked for with its button; a new value each time.
    @State private var jump: (group: EmojiGroup, count: Int)?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Rectangle().fill(MagpieTheme.floatingDivider).frame(height: 1)
            grid
            Rectangle().fill(MagpieTheme.floatingDivider).frame(height: 1)
            groups
        }
        .frame(width: Self.width)
        .frame(minHeight: 180, idealHeight: Self.height, maxHeight: Self.height)
        .floatingSurface(RoundedRectangle(cornerRadius: FloatingMetrics.panelRadius, style: .continuous))
        .onAppear {
            catalog.load()
            recents = catalog.recents
            showAll()
            isFocused = true
        }
        .onChange(of: catalog.sections.count) { _, _ in
            recents = catalog.recents
            showAll()
        }
        .onChange(of: query) { _, _ in search() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            MenuGlyph(icon: .search, size: 13).foregroundStyle(MagpieTheme.floatingMuted)
            TextField("", text: $query, prompt: Text("Search emoji").foregroundStyle(MagpieTheme.floatingMuted))
                .textFieldStyle(.plain)
                .font(.system(size: FloatingMetrics.menuText))
                .foregroundStyle(MagpieTheme.floatingInk)
                .focused($isFocused)
                .accessibilityLabel("Search emoji")
                .onKeyPress(.escape) { onClose(); return .handled }
                .onKeyPress(.return) {
                    if let highlighted, let emoji = emoji(at: highlighted) { pick(emoji) }
                    return .handled
                }
                .onKeyPress(.downArrow) { move(Self.columns) }
                .onKeyPress(.upArrow) { move(-Self.columns) }
                .onKeyPress(.rightArrow) { highlighted == nil ? .ignored : move(1) }
                .onKeyPress(.leftArrow) { highlighted == nil ? .ignored : move(-1) }
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
    }

    private var grid: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        EmojiRowView(row: row, highlighted: column(in: row), onPick: pick).equatable()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                // Not `.scrollPosition`: bound to a state it held the list in place.
                .onGeometryChange(for: EmojiGroup?.self) { [rows] content in
                    EmojiRow.group(at: -content.frame(in: .named("emojis")).minY, in: rows)
                } action: { currentGroup = $0 }
            }
            .coordinateSpace(.named("emojis"))
            .overlay {
                if rows.isEmpty, !query.isEmpty {
                    Text("No emoji found")
                        .font(.system(size: FloatingMetrics.panelText))
                        .foregroundStyle(MagpieTheme.floatingMuted)
                }
            }
            .onChange(of: highlighted) { _, place in
                guard let place, let row = rows.first(where: { $0.places.contains(place) }) else { return }
                scroller.scrollTo(row.id)
            }
            .onChange(of: jump?.count) { _, _ in
                if let jump { scroller.scrollTo(EmojiRow.headingID(jump.group), anchor: .top) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var groups: some View {
        HStack(spacing: 0) {
            ForEach(EmojiGroup.allCases.filter { $0 != .recent || !recents.isEmpty }, id: \.self) { group in
                EmojiGroupButton(group: group, isOn: query.isEmpty && group == currentGroup) {
                    if !query.isEmpty { query = ""; showAll() }
                    jump = (group, (jump?.count ?? 0) + 1)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
    }

    // MARK: -

    private func showAll() {
        var rows: [EmojiRow] = []
        var place = 0
        let sections = (recents.isEmpty ? [] : [(group: .recent, emojis: recents)]) + catalog.sections
        for section in sections {
            rows.append(EmojiRow(id: EmojiRow.headingID(section.group), group: section.group, heading: section.group.rawValue))
            rows += EmojiRow.rows(of: section.emojis, in: section.group, from: &place)
        }
        self.rows = rows
        highlighted = nil
    }

    private func search() {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return showAll() }
        var place = 0
        rows = EmojiRow.rows(of: catalog.matching(query), in: nil, from: &place)
        // Return takes the first one.
        highlighted = rows.isEmpty ? nil : 0
    }

    private func column(in row: EmojiRow) -> Int? {
        guard let highlighted, row.places.contains(highlighted) else { return nil }
        return highlighted - row.places.lowerBound
    }

    private func emoji(at place: Int) -> Emoji? {
        guard let row = rows.first(where: { $0.places.contains(place) }) else { return nil }
        return row.emojis[place - row.places.lowerBound]
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard let last = rows.last?.places.upperBound, last > 0 else { return .handled }
        if let highlighted {
            self.highlighted = min(max(highlighted + step, 0), last - 1)
        } else if step > 0 {
            highlighted = 0
        }
        return .handled
    }

    private func pick(_ emoji: Emoji) {
        catalog.remember(emoji)
        onPick(emoji.text)
    }
}

// MARK: - Rows

nonisolated struct EmojiRow: Identifiable, Equatable {
    let id: String
    /// Nil among search results.
    let group: EmojiGroup?
    var heading: String?
    var emojis: [Emoji] = []
    /// Of its emojis, among all on show.
    var places = 0..<0

    nonisolated static let headingHeight: CGFloat = 34

    /// The one whose rows are `offset` below the top.
    nonisolated static func group(at offset: CGFloat, in rows: [EmojiRow]) -> EmojiGroup? {
        var bottom: CGFloat = 0
        for row in rows {
            bottom += row.heading == nil ? EmojiPanel.cell.height : headingHeight
            if bottom > offset + 1 { return row.group }
        }
        return rows.last?.group
    }

    static func headingID(_ group: EmojiGroup) -> String { "heading \(group.rawValue)" }

    static func rows(of emojis: [Emoji], in group: EmojiGroup?, from place: inout Int) -> [EmojiRow] {
        stride(from: 0, to: emojis.count, by: EmojiPanel.columns).map { start in
            let part = Array(emojis[start..<min(start + EmojiPanel.columns, emojis.count)])
            defer { place += part.count }
            return EmojiRow(id: "\(group?.rawValue ?? "found") \(start)", group: group, emojis: part,
                            places: place..<(place + part.count))
        }
    }

    static func == (a: EmojiRow, b: EmojiRow) -> Bool {
        a.id == b.id && a.places == b.places && a.emojis == b.emojis
    }
}

private struct EmojiRowView: View, Equatable {
    let row: EmojiRow
    let highlighted: Int?
    let onPick: (Emoji) -> Void

    @State private var hovered: Int?

    static func == (a: EmojiRowView, b: EmojiRowView) -> Bool {
        a.row == b.row && a.highlighted == b.highlighted
    }

    var body: some View {
        if let heading = row.heading {
            Text(heading)
                .font(.system(size: FloatingMetrics.captionText, weight: .medium))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
                .frame(height: EmojiRow.headingHeight, alignment: .bottom)
        } else {
            // One picture per row: a button per emoji made the panel open late
            // (60 ms, measured).
            Image(decorative: EmojiRowImage.image(of: row.emojis), scale: EmojiRowImage.scale)
            .background(alignment: .leading) {
                if let column = hovered ?? highlighted {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(MagpieTheme.floatingHighlight)
                        .frame(width: EmojiPanel.cell.width, height: EmojiPanel.cell.height)
                        .offset(x: CGFloat(column) * EmojiPanel.cell.width)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let column = Int(point.x / EmojiPanel.cell.width)
                    let new = row.emojis.indices.contains(column) ? column : nil
                    if hovered != new { hovered = new }
                case .ended: hovered = nil
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                let column = Int(point.x / EmojiPanel.cell.width)
                if row.emojis.indices.contains(column) { onPick(row.emojis[column]) }
            }
            .help(hovered.map { row.emojis[$0].name } ?? "")
            .accessibilityChildren {
                HStack(spacing: 0) {
                    ForEach(row.emojis, id: \.self) { emoji in
                        Button(emoji.name) { onPick(emoji) }
                    }
                }
            }
        }
    }
}

private struct EmojiGroupButton: View {
    let group: EmojiGroup
    let isOn: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            MenuGlyph(icon: icon, size: 14)
                .foregroundStyle(isOn || isHovered ? MagpieTheme.floatingInk : MagpieTheme.floatingMuted)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background {
                    if isOn {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MagpieTheme.floatingHighlight)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(group.rawValue)
        .accessibilityLabel(group.rawValue)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var icon: MenuIcon {
        switch group {
        case .recent: return .recent
        case .smileys: return .emoji
        case .people: return .people
        case .nature: return .nature
        case .food: return .food
        case .travel: return .travel
        case .activities: return .activities
        case .objects: return .objects
        case .symbols: return .symbols
        case .flags: return .flags
        }
    }
}

/// Rows drawn once. The ones the panel opens with are drawn ahead, off the main
/// thread; the others as they scroll in (about one per frame).
nonisolated enum EmojiRowImage {
    static let scale: CGFloat = 2
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 120    // 190 KB each
        return cache
    }()
    private static let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 23, nil)

    static func image(of emojis: [Emoji]) -> CGImage {
        let key = emojis.map(\.text).joined() as NSString
        if let known = cache.object(forKey: key) { return known }
        let image = draw(emojis)
        cache.setObject(image, forKey: key)
        return image
    }

    private static func draw(_ emojis: [Emoji]) -> CGImage {
        let cell = EmojiPanel.cell
        let context = CGContext(
            data: nil, width: Int(cell.width * CGFloat(EmojiPanel.columns) * scale), height: Int(cell.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.scaleBy(x: scale, y: scale)
        for (column, emoji) in emojis.enumerated() {
            let string = NSAttributedString(string: emoji.text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let line = CTLineCreateWithAttributedString(string)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            context.textPosition = CGPoint(x: (CGFloat(column) + 0.5) * cell.width - width / 2,
                                           y: (cell.height - ascent + descent) / 2)
            CTLineDraw(line, context)
        }
        return context.makeImage()!
    }
}
