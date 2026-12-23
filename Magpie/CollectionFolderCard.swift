//
//  CollectionFolderCard.swift
//  Magpie
//
//  Cards for the Collections and Boards tabs, following the Cape "03 ·
//  Collections" and "04 · Boards" frames: a page header, white rounded cards
//  (two-print stack + type badges for collections, a mini dotted canvas for
//  boards) and a dashed "New …" card at the end.
//

import SwiftUI

// MARK: - Shared

enum PageCardStyle {
    static func surface(_ dark: Bool) -> Color { dark ? Color.white.opacity(0.05) : .white }
    static func hairline(_ dark: Bool) -> Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05) }
    static func title(_ dark: Bool) -> Color { dark ? Color.white.opacity(0.95) : Color(white: 0.07) }
    static func muted(_ dark: Bool) -> Color { dark ? Color.white.opacity(0.5) : Color(white: 0.53) }
}

extension View {
    /// White card with a hairline and the design's faint drop shadow. A blue
    /// ring marks the card whose right-click menu is open.
    func pageCard(radius: CGFloat, isDarkMode: Bool, isMenuTarget: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(shape.fill(PageCardStyle.surface(isDarkMode)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(PageCardStyle.hairline(isDarkMode), lineWidth: 1))
            .shadow(color: .black.opacity(isDarkMode ? 0 : 0.04), radius: 1, y: 1)
            .overlay(
                shape.inset(by: -3)
                    .strokeBorder(MagpieTheme.accent, lineWidth: 3)
                    .opacity(isMenuTarget ? 1 : 0)
            )
            .animation(MagpieTheme.microMotion, value: isMenuTarget)
    }
}

/// "Collections / 6 collections · 48 saves" on the left, a glass "+ New …"
/// pill on the right.
struct PageHeader: View {
    let title: String
    let subtitle: String
    let actionTitle: String
    let isDarkMode: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(PageCardStyle.title(isDarkMode))
                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(PageCardStyle.muted(isDarkMode))
            }
            Spacer()
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text(actionTitle)
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(PageCardStyle.title(isDarkMode))
                .padding(.leading, 13)
                .padding(.trailing, 16)
                .frame(height: 38)
                .toolbarPill()
                .contentShape(Capsule())
            }
            .buttonStyle(.microAnimated)
        }
    }
}

/// Dashed "+ New collection" / "+ New board" card.
struct NewItemCard: View {
    let title: String
    let height: CGFloat
    let radius: CGFloat
    let isDarkMode: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .regular))
            Text(title)
                .font(.system(size: 15))
        }
        .foregroundStyle(isDarkMode ? Color.white.opacity(0.45) : Color(white: 0.47))
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    isDarkMode ? Color.white.opacity(0.18) : Color(white: 0.8),
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - Collection card

struct CollectionFolderCard: View {
    let title: String
    let count: Int
    let items: [AssetItem]
    let isDarkMode: Bool
    var isMenuTarget = false
    var isUnassigned = false

    static let height: CGFloat = 256

    /// Alternate the tilt of the back print per collection, like the design.
    private var backTilt: Double {
        var hasher = Hasher()
        hasher.combine(title)
        return hasher.finalize() % 2 == 0 ? 6 : -6
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            stack
                .frame(height: 170)

            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PageCardStyle.title(isDarkMode))
                        .lineLimit(1)
                    Text("\(count) \(count == 1 ? "save" : "saves")")
                        .font(.system(size: 13))
                        .foregroundStyle(PageCardStyle.muted(isDarkMode))
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    ForEach(Self.typeBadges(items), id: \.self) { badge in
                        Text(badge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(isDarkMode ? Color.white.opacity(0.55) : Color(white: 0.4))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isDarkMode ? Color.white.opacity(0.08) : Color(white: 0.94))
                            )
                    }
                }
                .padding(.bottom, 2)
            }
            .padding(.top, 16)
        }
        .padding(16)
        .frame(height: Self.height)
        .pageCard(radius: 18, isDarkMode: isDarkMode, isMenuTarget: isMenuTarget)
        .opacity(isUnassigned ? 0.75 : 1)
    }

    @ViewBuilder
    private var stack: some View {
        let previews = items.filter { !$0.relativeFilePath.isEmpty }.prefix(2)
        if isUnassigned || previews.isEmpty {
            Image(systemName: "folder")
                .font(.system(size: 50, weight: .ultraLight))
                .foregroundStyle(isDarkMode ? Color.white.opacity(0.3) : Color(white: 0.73))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    if previews.count > 1 {
                        printTile(previews[previews.startIndex + 1], width: w * 0.75, height: 120)
                            .rotationEffect(.degrees(backTilt))
                            .offset(x: w * 0.17, y: 6)
                    }
                    printTile(previews[previews.startIndex], width: w * 0.84, height: 136)
                        .offset(x: w * 0.06, y: 30)
                }
            }
        }
    }

    private func printTile(_ item: AssetItem, width: CGFloat, height: CGFloat) -> some View {
        CachedImageView(relativePath: item.relativeFilePath, maxSize: 400, contentMode: .fill)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }

    /// Short type labels for what the collection holds, in a fixed order.
    static func typeBadges(_ items: [AssetItem]) -> [String] {
        let order: [(AssetType, String)] = [
            (.image, "IMG"), (.gif, "GIF"), (.video, "VIDEO"), (.webLink, "LINK"),
            (.codeSnippet, "CODE"), (.skill, "SKILL"), (.mcpServer, "MCP"),
        ]
        let present = Set(items.map(\.assetType))
        return order.filter { present.contains($0.0) }.prefix(3).map(\.1)
    }
}

// MARK: - Board card

struct BoardCard: View {
    let board: Board
    /// Asset id → relative file path, for the board's image items.
    let imagePaths: [UUID: String]
    let isDarkMode: Bool
    var isMenuTarget = false
    let onMore: (CGPoint) -> Void

    static let canvasHeight: CGFloat = 250
    static let height: CGFloat = 318

    var body: some View {
        VStack(spacing: 0) {
            BoardMiniCanvas(board: board, imagePaths: imagePaths)
                .frame(height: Self.canvasHeight)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(board.title.isEmpty ? "Untitled board" : board.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PageCardStyle.title(isDarkMode))
                        .lineLimit(1)
                    Text("\(board.items.count) \(board.items.count == 1 ? "item" : "items") · \(Self.editedLabel(board.dateModified))")
                        .font(.system(size: 13))
                        .foregroundStyle(PageCardStyle.muted(isDarkMode))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                GeometryReader { geo in
                    Button {
                        let f = geo.frame(in: .named("gallerySpace"))
                        onMore(CGPoint(x: f.midX, y: f.maxY))
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(isDarkMode ? Color.white.opacity(0.4) : Color(white: 0.67))
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.microAnimated)
                    .help("More")
                }
                .frame(width: 32, height: 32)
            }
            .padding(.horizontal, 18)
            .frame(maxHeight: .infinity)
        }
        .frame(height: Self.height)
        .pageCard(radius: 20, isDarkMode: isDarkMode, isMenuTarget: isMenuTarget)
    }

    /// "Edited just now", "Edited 2 hours ago", "Yesterday", "Dec 18".
    static func editedLabel(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Edited just now" }
        if calendar.isDateInToday(date) {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .full
            return "Edited " + f.localizedString(for: date, relativeTo: now)
        }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMM d" : "MMM d, yyyy")
        return f.string(from: date)
    }
}

/// A scaled-down, read-only view of the board's own layout on the dark dotted
/// canvas. Draws at most 16 items (top of the stack) to keep the grid light.
struct BoardMiniCanvas: View {
    let board: Board
    let imagePaths: [UUID: String]

    private static let background = Color(red: 21/255, green: 21/255, blue: 23/255)
    private static let maxItems = 16

    var body: some View {
        let items = Array(board.items.sorted { $0.zIndex < $1.zIndex }.suffix(Self.maxItems))
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Self.background
                dotGrid(size: geo.size)

                if items.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "square.dashed")
                            .font(.system(size: 24, weight: .light))
                        Text("Empty board")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.3))
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    let fit = Self.fit(items, in: geo.size)
                    ForEach(items) { item in
                        itemView(item, scale: fit.scale)
                            .frame(width: max(2, item.width * fit.scale), height: max(2, item.height * fit.scale))
                            .rotationEffect(.degrees(item.rotation))
                            .position(
                                x: (item.x + item.width / 2) * fit.scale + fit.offset.x,
                                y: (item.y + item.height / 2) * fit.scale + fit.offset.y
                            )
                    }
                }
            }
        }
        .clipped()
    }

    private func dotGrid(size: CGSize) -> some View {
        Canvas { context, size in
            let step: CGFloat = 14
            var path = Path()
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    path.addEllipse(in: CGRect(x: x - 0.5, y: y - 0.5, width: 1, height: 1))
                    x += step
                }
                y += step
            }
            context.fill(path, with: .color(.white.opacity(0.08)))
        }
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder
    private func itemView(_ item: BoardItem, scale: CGFloat) -> some View {
        switch item.kind {
        case .image:
            if let id = item.assetID, let path = imagePaths[id], !path.isEmpty {
                CachedImageView(relativePath: path, maxSize: 300, contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 6)
            } else {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.08))
            }
        case .note:
            Text(item.text ?? "")
                .font(.system(size: max(5, (item.fontSize ?? 15) * scale)))
                .foregroundStyle(Color(boardHex: item.textColorHex ?? BoardPalette.defaultNoteText))
                .padding(8 * scale)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(boardHex: item.fillColorHex ?? BoardPalette.defaultNoteFill))
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .shadow(color: .black.opacity(0.4), radius: 6, y: 4)
        case .text:
            Text(item.text ?? "")
                .font(.system(size: max(5, (item.fontSize ?? 24) * scale), weight: item.isBold ? .bold : .regular))
                .foregroundStyle(Color(boardHex: item.textColorHex ?? BoardPalette.defaultText))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .shape:
            shapeView(item)
        case .frame:
            RoundedRectangle(cornerRadius: 6 * scale + 2, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                .background(RoundedRectangle(cornerRadius: 6 * scale + 2, style: .continuous).fill(Color.white.opacity(0.03)))
        }
    }

    @ViewBuilder
    private func shapeView(_ item: BoardItem) -> some View {
        let stroke = Color(boardHex: BoardPalette.defaultStroke).opacity(0.7)
        let fill = item.fillColorHex.map { Color(boardHex: $0) }
        switch ShapeKind(rawValue: item.shapeKindRaw ?? "") ?? .rectangle {
        case .ellipse:
            if let fill { Ellipse().fill(fill) } else { Ellipse().strokeBorder(stroke, lineWidth: 1) }
        case .line, .arrow, .elbowArrow:
            GeometryReader { g in
                Path { p in
                    let w = g.size.width, h = g.size.height
                    let start = CGPoint(x: item.flipH ? w : 0, y: item.flipV ? h : 0)
                    let end = CGPoint(x: item.flipH ? 0 : w, y: item.flipV ? 0 : h)
                    p.move(to: start)
                    p.addLine(to: end)
                }
                .stroke(stroke, lineWidth: 1)
            }
        default:
            if let fill { RoundedRectangle(cornerRadius: 2).fill(fill) } else { RoundedRectangle(cornerRadius: 2).strokeBorder(stroke, lineWidth: 1) }
        }
    }

    /// Scale and offset that fit the items' bounding box into `size` with a
    /// margin, never enlarging past 100 %.
    private static func fit(_ items: [BoardItem], in size: CGSize) -> (scale: CGFloat, offset: CGPoint) {
        let minX = items.map(\.x).min() ?? 0
        let minY = items.map(\.y).min() ?? 0
        let maxX = items.map { $0.x + $0.width }.max() ?? 1
        let maxY = items.map { $0.y + $0.height }.max() ?? 1
        let bw = max(1, maxX - minX), bh = max(1, maxY - minY)
        let margin: CGFloat = 22
        let scale = min(1, (size.width - margin * 2) / bw, (size.height - margin * 2) / bh)
        let offset = CGPoint(
            x: (size.width - bw * scale) / 2 - minX * scale,
            y: (size.height - bh * scale) / 2 - minY * scale
        )
        return (scale, offset)
    }
}
