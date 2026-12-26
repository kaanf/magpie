//
//  CollectionFolderCard.swift
//  Magpie
//
//  Cards for the Collections and Boards tabs, following the Cape "03 ·
//  Collections" and "04 · Boards" frames: a page header, tinted acrylic folders
//  for collections, white cards with a mini dotted canvas for boards, and a
//  dashed "New …" card at the end.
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
            .elevation(.low)
            .overlay(
                shape.inset(by: -3)
                    .strokeBorder(MagpieTheme.accent, lineWidth: 3)
                    .opacity(isMenuTarget ? 1 : 0)
            )
            .animation(MagpieTheme.microMotion, value: isMenuTarget)
    }
}

/// "Collections / 6 collections · 48 saves". The page's "New …" button is the
/// toolbar's blue one (`GalleryGridView.primaryAction`).
struct PageHeader: View {
    let title: String
    let subtitle: String
    let isDarkMode: Bool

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
        }
    }
}

/// Dashed "+ New board" card.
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

/// A folder made of tinted acrylic: the collection's latest saves stand inside
/// as prints, and the folder takes its hue from the colors of those saves.
/// On hover the front pocket tips open and the prints rise and fan out.
/// Satin, not glossy: the Aqua gel stays reserved for primary buttons.
struct CollectionFolderCard: View {
    let title: String
    let count: Int
    let items: [AssetItem]
    let isDarkMode: Bool
    var isMenuTarget = false
    var isUnassigned = false

    @State private var isHovered = false

    static let height: CGFloat = 256
    /// Room above the folder for the prints that stick out.
    static let folderTop: CGFloat = 34
    static let pocketHeight: CGFloat = 122

    private var isOpen: Bool { isHovered || isMenuTarget }

    var body: some View {
        let palette = CollectionPalette(items: items, neutral: isUnassigned)
        let prints = Array(items.lazy.filter { !$0.relativeFilePath.isEmpty }.prefix(3))

        ZStack(alignment: .bottom) {
            back(palette)
                .padding(.top, Self.folderTop)

            GeometryReader { geo in
                // Back to front, so the newest save is in front.
                ForEach(Array(prints.enumerated().reversed()), id: \.element.id) { index, item in
                    print(item, index: index, of: prints.count, in: geo.size)
                }
            }

            pocket(palette)
        }
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(MagpieTheme.uiMotion, value: isOpen)
    }

    // MARK: Back panel

    private func back(_ palette: CollectionPalette) -> some View {
        let shape = FolderShape()
        return shape
            .fill(LinearGradient(colors: palette.back(isDarkMode), startPoint: .top, endPoint: .bottom))
            .overlay(
                shape.stroke(
                    LinearGradient(colors: [.white.opacity(isDarkMode ? 0.28 : 0.75), .white.opacity(0)],
                                   startPoint: .top, endPoint: .center),
                    lineWidth: 1
                )
            )
            .elevation(.low)
            .background(
                // Blue ring while this card's right-click menu is open.
                shape.stroke(MagpieTheme.accent, lineWidth: 6)
                    .opacity(isMenuTarget ? 1 : 0)
            )
    }

    // MARK: Prints

    private func print(_ item: AssetItem, index: Int, of total: Int, in size: CGSize) -> some View {
        let box = Self.printSize(aspect: item.aspectRatio, maxWidth: size.width * 0.56)
        let pose = Self.pose(index: index, total: total, open: isOpen)
        return CachedImageView(relativePath: item.relativeFilePath, maxSize: 400, contentMode: .fill,
                               placeholderTint: MagpieTheme.fg(0.12))
            .frame(width: box.width - 8, height: box.height - 8)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isDarkMode ? Color(white: 0.9) : .white)
            )
            .elevation(.mid)
            .rotationEffect(.degrees(pose.angle), anchor: .bottom)
            .position(x: size.width * (0.5 + pose.x), y: pose.top + box.height / 2)
    }

    /// The print's real proportions, kept within a range that fits the folder.
    private static func printSize(aspect: CGFloat, maxWidth: CGFloat) -> CGSize {
        let ratio = aspect.isFinite && aspect > 0 ? min(1.5, max(0.8, aspect)) : 1
        let width = min(maxWidth, 165 * ratio)
        // Tall enough that its lower edge always stays hidden in the pocket.
        return CGSize(width: width, height: max(165, width / ratio))
    }

    /// Where print `index` stands: horizontal shift (share of the width), top
    /// edge and tilt. One print stands alone, two lean apart, three fan out.
    private static func pose(index: Int, total: Int, open: Bool) -> (x: CGFloat, top: CGFloat, angle: Double) {
        let side: CGFloat = total == 1 ? 0
            : total == 2 ? (index == 0 ? -1 : 1)
            : [0, -1, 1][index]
        let spread: CGFloat = open ? 0.19 : 0.15
        let rest: CGFloat = side == 0 ? 20 : 28
        return (side * spread, open ? rest - 14 : rest, Double(side) * (open ? 8 : 5))
    }

    // MARK: Front pocket

    private func pocket(_ palette: CollectionPalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 3) {
            Spacer(minLength: 0)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.ink(isDarkMode))
                .lineLimit(1)
            HStack(spacing: 8) {
                Text(count == 0 ? "Empty" : "\(count) \(count == 1 ? "save" : "saves")")
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(palette.ink(isDarkMode).opacity(0.75))
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    ForEach(Array(palette.beads.enumerated()), id: \.offset) { _, color in
                        AquaBead(color: color, size: 13)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        // Etched into the acrylic: a light line under the letters.
        .shadow(color: isDarkMode ? .black.opacity(0.35) : .white.opacity(0.6), radius: 0, y: 1)
        .padding(.horizontal, 16)
        .padding(.bottom, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.pocketHeight)
        .background(
            ZStack {
                // Clear at the lip, so the prints show through; solid under the text.
                shape.fill(LinearGradient(stops: palette.front(isDarkMode), startPoint: .top, endPoint: .bottom))
                // Soft light falling on the upper half.
                shape.fill(LinearGradient(colors: [.white.opacity(isDarkMode ? 0.12 : 0.4), .white.opacity(0)],
                                          startPoint: .top, endPoint: .center))
                // Lit lip at the top, thin shade along the bottom.
                shape.strokeBorder(
                    LinearGradient(stops: [
                        .init(color: .white.opacity(isDarkMode ? 0.42 : 0.95), location: 0),
                        .init(color: .white.opacity(isDarkMode ? 0.08 : 0.25), location: 0.4),
                        .init(color: .black.opacity(isDarkMode ? 0.3 : 0.1), location: 1),
                    ], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
            .compositingGroup()
            .elevation(.mid)
        )
        .rotation3DEffect(.degrees(isOpen ? -20 : 0), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.35)
    }
}

/// Folder silhouette: rounded body with a tab on the upper left.
struct FolderShape: Shape {
    var radius: CGFloat = 16
    var tabHeight: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        let tabEnd = rect.minX + rect.width * 0.36
        let slope: CGFloat = 12
        let shoulder = rect.minY + tabHeight
        let tabRadius: CGFloat = 12
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                 tangent2End: CGPoint(x: tabEnd, y: rect.minY), radius: tabRadius)
        p.addLine(to: CGPoint(x: tabEnd - slope, y: rect.minY))
        p.addCurve(to: CGPoint(x: tabEnd + slope, y: shoulder),
                   control1: CGPoint(x: tabEnd, y: rect.minY),
                   control2: CGPoint(x: tabEnd, y: shoulder))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: shoulder),
                 tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                 tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                 tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        p.closeSubpath()
        return p
    }
}

/// The folder's colors, derived from the saves inside. Only the hue comes from
/// the images; brightness is fixed per theme, so the title is always readable.
struct CollectionPalette {
    private let hue: Double
    /// 0 = silver / graphite, 1 = full tint.
    private let strength: Double
    let beads: [Color]

    init(items: [AssetItem], neutral: Bool) {
        // The newest saves are enough, and keep this cheap on large collections.
        let colors = items.prefix(8)
            .flatMap { ($0.dominantColorsHex ?? []).prefix(4) }
            .compactMap(Self.parse)

        // Vote for a hue in 12 buckets, vivid colors counting more.
        var buckets = [(weight: Double, color: NSColor, best: Double)](repeating: (0, .gray, 0), count: 12)
        for color in colors {
            let vividness = Double(color.saturationComponent * color.brightnessComponent)
            guard vividness > 0.12 else { continue }
            let index = min(11, Int(color.hueComponent * 12))
            buckets[index].weight += vividness
            if vividness > buckets[index].best {
                buckets[index].best = vividness
                buckets[index].color = color
            }
        }
        let ranked = buckets.filter { $0.weight > 0 }.sorted { $0.weight > $1.weight }
        beads = ranked.prefix(3).map { Color(nsColor: $0.color) }
        if !neutral, let top = ranked.first {
            hue = Double(top.color.hueComponent)
            strength = min(1, 0.45 + top.best * 0.7)
        } else {
            hue = 0
            strength = 0
        }
    }

    func back(_ dark: Bool) -> [Color] {
        dark ? [tone(0.52, 0.42), tone(0.56, 0.28)] : [tone(0.40, 0.84), tone(0.44, 0.74)]
    }

    func front(_ dark: Bool) -> [Gradient.Stop] {
        let top = dark ? tone(0.46, 0.36) : tone(0.22, 0.95)
        let bottom = dark ? tone(0.52, 0.25) : tone(0.28, 0.91)
        return [
            .init(color: top.opacity(0.74), location: 0),
            .init(color: top.opacity(0.95), location: 0.45),
            .init(color: bottom, location: 1),
        ]
    }

    func ink(_ dark: Bool) -> Color { dark ? tone(0.06, 0.98) : tone(0.65, 0.20) }

    private func tone(_ saturation: Double, _ brightness: Double) -> Color {
        Color(hue: hue, saturation: saturation * strength, brightness: brightness)
    }

    private static func parse(_ string: String) -> NSColor? {
        let hex = string.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255,
                       green: CGFloat(value >> 8 & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

/// "New collection": the same folder as a dashed outline with a clear Aqua
/// lens, which is where the first saves will go.
struct NewCollectionCard: View {
    let isDarkMode: Bool
    @State private var isHovered = false

    var body: some View {
        FolderShape()
            .fill(MagpieTheme.fg(isHovered ? 0.05 : 0.02))
            .overlay(
                FolderShape().stroke(MagpieTheme.fg(isHovered ? 0.34 : 0.2),
                                     style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            )
            .overlay {
                VStack(spacing: 12) {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .aquaSecondaryInk()
                        .frame(width: 40, height: 40)
                        .background(AquaSecondary(shape: Circle()))
                    Text("New collection")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(PageCardStyle.muted(isDarkMode))
                }
                .padding(.top, 16)
            }
            .padding(.top, CollectionFolderCard.folderTop)
            .frame(height: CollectionFolderCard.height)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .animation(MagpieTheme.microMotion, value: isHovered)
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

/// A scaled-down, read-only view of the board's own layout on the dotted
/// canvas. Draws at most 16 items (top of the stack) to keep the grid light.
struct BoardMiniCanvas: View {
    let board: Board
    let imagePaths: [UUID: String]

    private static let background = MagpieTheme.adaptive(
        light: Color(red: 0.95, green: 0.95, blue: 0.94),
        dark: Color(red: 21/255, green: 21/255, blue: 23/255)
    )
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
                    .foregroundStyle(MagpieTheme.fg(0.3))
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
            context.fill(path, with: .color(MagpieTheme.fg(0.08)))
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
                    .elevation(.low)
            } else {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(MagpieTheme.fg(0.08))
            }
        case .note:
            Text(item.text ?? "")
                .font(.system(size: max(5, (item.fontSize ?? 15) * scale)))
                .foregroundStyle(Color(boardHex: item.textColorHex ?? BoardPalette.defaultNoteText))
                .padding(8 * scale)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(boardHex: item.fillColorHex ?? BoardPalette.defaultNoteFill))
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .elevation(.low)
        case .text:
            Text(item.text ?? "")
                .font(.system(size: max(5, (item.fontSize ?? 24) * scale), weight: item.isBold ? .bold : .regular))
                .foregroundStyle(BoardPalette.ink(item.textColorHex))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .shape:
            shapeView(item)
        case .frame:
            RoundedRectangle(cornerRadius: 6 * scale + 2, style: .continuous)
                .strokeBorder(MagpieTheme.fg(0.18), lineWidth: 1)
                .background(RoundedRectangle(cornerRadius: 6 * scale + 2, style: .continuous).fill(MagpieTheme.fg(0.03)))
        }
    }

    @ViewBuilder
    private func shapeView(_ item: BoardItem) -> some View {
        let stroke = BoardPalette.ink(nil).opacity(0.7)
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
