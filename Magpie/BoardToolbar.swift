//
//  BoardToolbar.swift
//  Magpie
//
//  The left floating tool palette (design: Golden Gate × Aqua → 07 Board):
//  a top-lit light panel with a hairline rim; the active tool is pressed in
//  grey (`AquaPressed`), never blue. Export lives in the toolbar band.
//

import SwiftUI

struct BoardToolbar: View {
    @Bindable var vm: BoardViewModel
    var onUndo: () -> Void
    var onRedo: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(spacing: 4) {
                toolButton(
                    symbol: "cursorarrow",
                    help: "Select / Move (V)",
                    isActive: vm.tool == .select && !vm.showLibraryPanel && !vm.showShapeFlyout
                ) {
                    vm.tool = .select
                    vm.showShapeFlyout = false
                }

                toolButton(
                    symbol: "photo",
                    help: "Add image",
                    isActive: vm.showLibraryPanel
                ) {
                    vm.tool = .select
                    vm.showShapeFlyout = false
                    vm.showLibraryPanel = true
                }

                toolButton(
                    symbol: "note",
                    help: "Add note (click the canvas)",
                    isActive: vm.tool == .addNote
                ) {
                    vm.tool = .addNote
                    vm.showShapeFlyout = false
                }

                toolButton(
                    text: "Aa",
                    help: "Add text (click the canvas)",
                    isActive: vm.tool == .addText
                ) {
                    vm.tool = .addText
                    vm.showShapeFlyout = false
                }

                toolButton(
                    symbol: "square.on.circle",
                    help: "Shapes",
                    isActive: (vm.tool.isShape && vm.tool != .addShape(.arrow)) || vm.showShapeFlyout
                ) {
                    vm.showShapeFlyout.toggle()
                }

                toolButton(
                    symbol: "rectangle.dashed",
                    help: "Frame (drag on the canvas)",
                    isActive: vm.tool == .addFrame
                ) {
                    vm.tool = .addFrame
                    vm.showShapeFlyout = false
                }

                toolButton(
                    symbol: "arrow.up.right",
                    help: "Arrow (drag on the canvas)",
                    isActive: vm.tool == .addShape(.arrow)
                ) {
                    vm.tool = .addShape(.arrow)
                    vm.showShapeFlyout = false
                }

                EtchedDivider(length: 22)
                    .padding(.vertical, 3)

                toolButton(
                    symbol: "arrow.uturn.backward",
                    help: "Undo (⌘Z)",
                    isActive: false,
                    isEnabled: vm.canUndo,
                    action: onUndo
                )

                toolButton(
                    symbol: "arrow.uturn.forward",
                    help: "Redo (⌘⇧Z)",
                    isActive: false,
                    isEnabled: vm.canRedo,
                    action: onRedo
                )
            }
            .padding(6)
            .background(BoardPanelSurface(cornerRadius: 12))

            if vm.showShapeFlyout {
                shapeFlyout
                    .transition(.opacity.combined(with: .offset(x: -6)))
            }
        }
        .animation(MagpieTheme.uiMotion, value: vm.showShapeFlyout)
    }

    // MARK: - Shape flyout

    private var shapeFlyout: some View {
        VStack(spacing: 2) {
            flyoutRow("Rectangle", "rectangle", "R", .rectangle)
            flyoutRow("Ellipse", "circle", "E", .ellipse)
            flyoutRow("Triangle", "triangle", "Y", .triangle)
            Rectangle().fill(MagpieTheme.fg(0.07)).frame(height: 1).padding(.horizontal, 4).padding(.vertical, 2)
            flyoutRow("Line", "line.diagonal", "L", .line)
            flyoutRow("Arrow", "line.diagonal.arrow", "A", .arrow)
            flyoutRow("Elbow arrow", "arrow.turn.right.down", "B", .elbowArrow)
        }
        .padding(6)
        .frame(width: 188)
        .background(BoardPanelSurface(cornerRadius: 12))
        .fixedSize()
    }

    private func flyoutRow(_ title: String, _ symbol: String, _ key: String, _ kind: ShapeKind) -> some View {
        ShapeFlyoutRow(title: title, symbol: symbol, key: key) {
            vm.tool = .addShape(kind)
            vm.showShapeFlyout = false
        }
    }

    private func toolButton(
        symbol: String? = nil,
        text: String? = nil,
        help: String,
        isActive: Bool,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .medium))
                } else if let text {
                    // The text tool reads as type: a serif "Aa".
                    Text(text)
                        .font(.custom("Georgia", size: 15))
                }
            }
            .foregroundStyle(MagpieTheme.fg(isEnabled ? 0.8 : 0.28))
            .frame(width: 32, height: 32)
            .background {
                if isActive {
                    AquaPressed(shape: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.microAnimated)
        .disabled(!isEnabled)
        .help(help)
    }
}

/// One row in the shape flyout (icon + name + hotkey hint), with hover highlight.
private struct ShapeFlyoutRow: View {
    let title: String
    let symbol: String
    let key: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MagpieTheme.fg(0.85))
                    .frame(width: 18, alignment: .center)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MagpieTheme.fg(1))
                Spacer(minLength: 8)
                Text(key)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg(0.35))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? MagpieTheme.fg(0.10) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Floating board panel (tool palette, selection bar, minimap, flyouts):
/// a calm top-lit surface with a hairline rim and a soft drop shadow
/// (design: Golden Gate × Aqua → 07 Board).
struct BoardPanelSurface: View {
    var cornerRadius: CGFloat = 12
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(LinearGradient(
                colors: dark
                    ? [Color(white: 0.21), Color(white: 0.17)]
                    : [Color(white: 0.993), Color(white: 0.942)],
                startPoint: .top,
                endPoint: .bottom
            ))
            .overlay(shape.strokeBorder(Color.black.opacity(dark ? 0.6 : 0.2), lineWidth: 0.5))
            .overlay(
                // Light catch along the top edge (Aqua lit-from-above).
                shape.inset(by: 0.5)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(dark ? 0.08 : 0.8), .clear], startPoint: .top, endPoint: .center), lineWidth: 0.5)
            )
            .elevation(.mid)
    }
}

extension MagpieTheme {
    /// Floating board control surface: zoom pill, shape flyout, selection and
    /// text toolbars, colour popovers. Dark value is the original design.
    static let boardControl = adaptive(
        light: Color(white: 0.995),
        dark: Color(red: 0.14, green: 0.14, blue: 0.155)
    )
}
