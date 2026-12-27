//
//  BoardMiniCanvas.swift
//  Magpie
//
//  The picture of a board on the Boards page.
//

import SwiftUI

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
                CachedImageView(relativePath: path, maxSize: 300, contentMode: .fill, usesLayer: true)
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
