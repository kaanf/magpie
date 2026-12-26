//
//  BoardMinimap.swift
//  Magpie
//
//  Bottom-left overview of the board (design: Golden Gate × Aqua → 07 Board):
//  every item as a small coloured block plus a blue rectangle for the part of
//  the board on screen. Click or drag on it to move the view there.
//

import SwiftUI

struct BoardMinimap: View {
    let board: Board
    @Bindable var vm: BoardViewModel
    let assetByID: [UUID: AssetItem]

    @Environment(\.colorScheme) private var colorScheme
    /// Mapping frozen while dragging, so the map doesn't rescale under the
    /// pointer as the viewport moves.
    @State private var dragMapping: Mapping?

    static let size = CGSize(width: 150, height: 96)
    private let inset: CGFloat = 8

    var body: some View {
        if !board.items.isEmpty {
            let map = dragMapping ?? mapping()
            Canvas { context, _ in
                draw(context: context, map: map)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(MagpieTheme.adaptive(light: Color.white.opacity(0.85), dark: Color(white: 0.16).opacity(0.9)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.black.opacity(colorScheme == .dark ? 0.6 : 0.2), lineWidth: 0.5)
                    )
                    .elevation(.mid)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragMapping == nil { dragMapping = map }
                        jump(to: value.location, map: dragMapping ?? map)
                    }
                    .onEnded { _ in
                        dragMapping = nil
                        vm.persist(to: board)
                    }
            )
            .help("Board overview — click to move there")
            .transition(.opacity)
        }
    }

    // MARK: - Mapping

    /// Canvas → minimap transform: the union of every item and the viewport,
    /// fitted (aspect kept) inside the minimap with a small inset.
    struct Mapping {
        var origin: CGPoint   // canvas point at the minimap's inset corner
        var scale: CGFloat
        var offset: CGPoint   // centring inside the minimap

        func toMap(_ r: CGRect) -> CGRect {
            CGRect(
                x: (r.minX - origin.x) * scale + offset.x,
                y: (r.minY - origin.y) * scale + offset.y,
                width: r.width * scale,
                height: r.height * scale
            )
        }

        func toCanvas(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x - offset.x) / scale + origin.x, y: (p.y - offset.y) / scale + origin.y)
        }
    }

    private var viewportRect: CGRect {
        let z = max(vm.zoom, 0.0001)
        return CGRect(
            x: -vm.pan.width / z,
            y: -vm.pan.height / z,
            width: vm.viewportSize.width / z,
            height: vm.viewportSize.height / z
        )
    }

    private func mapping() -> Mapping {
        var bounds = board.items.reduce(CGRect.null) { $0.union(rect(of: $1)) }
        bounds = bounds.insetBy(dx: -40, dy: -40)
        // The viewport is always on the map (design: it frames the items).
        if vm.viewportSize.width > 0 { bounds = bounds.union(viewportRect) }

        let availW: CGFloat = Self.size.width - inset * 2
        let availH: CGFloat = Self.size.height - inset * 2
        let bw: CGFloat = max(bounds.width, 1)
        let bh: CGFloat = max(bounds.height, 1)
        let scale: CGFloat = min(availW / bw, availH / bh)
        let ox: CGFloat = inset + (availW - bw * scale) / 2
        let oy: CGFloat = inset + (availH - bh * scale) / 2
        let offset = CGPoint(x: ox, y: oy)
        return Mapping(origin: bounds.origin, scale: scale, offset: offset)
    }

    private func rect(of item: BoardItem) -> CGRect {
        CGRect(x: item.x, y: item.y, width: item.width, height: item.height)
    }

    // MARK: - Drawing

    private func draw(context: GraphicsContext, map: Mapping) {
        let dark = colorScheme == .dark
        for item in board.items.sorted(by: { $0.zIndex < $1.zIndex }) {
            let r = map.toMap(rect(of: item))
            let path = Path(roundedRect: r, cornerRadius: 2)
            switch item.kind {
            case .frame:
                context.stroke(path, with: .color(Color.black.opacity(dark ? 0 : 0.2)), lineWidth: 0.5)
                if dark { context.stroke(path, with: .color(Color.white.opacity(0.2)), lineWidth: 0.5) }
            case .text:
                context.fill(Path(roundedRect: r.insetBy(dx: 0, dy: r.height * 0.3), cornerRadius: 1),
                             with: .color((dark ? Color.white : Color.black).opacity(0.35)))
            case .shape where item.shapeKind == .line || item.shapeKind == .arrow || item.shapeKind == .elbowArrow:
                var line = Path()
                line.move(to: CGPoint(x: r.minX, y: r.maxY))
                line.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                context.stroke(line, with: .color((dark ? Color.white : Color.black).opacity(0.45)), lineWidth: 1)
            default:
                context.fill(path, with: .color(color(of: item)))
            }
        }

        let view = map.toMap(viewportRect)
        let viewPath = Path(roundedRect: view, cornerRadius: 2)
        context.fill(viewPath, with: .color(MagpieTheme.accent.opacity(0.07)))
        context.stroke(viewPath, with: .color(MagpieTheme.accent), lineWidth: 1.5)
    }

    private func color(of item: BoardItem) -> Color {
        switch item.kind {
        case .image:
            if let hex = item.assetID.flatMap({ assetByID[$0] })?.dominantColorsHex?.first {
                return Color(boardHex: hex)
            }
            return Color.gray.opacity(0.5)
        case .note:
            return Color(boardHex: item.fillColorHex ?? BoardPalette.defaultNoteFill)
        case .shape:
            return Color(boardHex: item.fillColorHex ?? BoardPalette.defaultShapeFill)
        default:
            return Color.gray.opacity(0.4)
        }
    }

    // MARK: - Navigation

    /// Centre the viewport on the canvas point under `location`.
    private func jump(to location: CGPoint, map: Mapping) {
        let target = map.toCanvas(location)
        vm.pan = CGSize(
            width: vm.viewportSize.width / 2 - target.x * vm.zoom,
            height: vm.viewportSize.height / 2 - target.y * vm.zoom
        )
    }
}
