//
//  CutoutMenu.swift
//  Magpie
//
//  The bottom menu while a background is removed: the wait, the result, the
//  brush. (Design: Cape → "Redesign flow" → 21.2–21.7)
//

import SwiftUI

struct CutoutMenu: View {
    @Bindable var session: CutoutSession

    var body: some View {
        HStack(spacing: 0) {
            switch session.phase {
            case .idle: EmptyView()
            case .working: working.transition(.opacity)
            case .result: result.transition(.opacity)
            case .touchUp: touchUp.transition(.opacity)
            }
        }
        .fixedSize()
    }

    private var line: some View {
        Rectangle().fill(MagpieTheme.fg(0.12)).frame(width: 1, height: 20).padding(.horizontal, 5)
    }

    // MARK: - Working

    private var working: some View {
        HStack(spacing: 0) {
            ProgressView()
                .controlSize(.small)
                .padding(.leading, 18)
                .padding(.trailing, 12)
            Text("Removing background…")
                .font(.system(size: FloatingMetrics.menuText))
                .foregroundStyle(MagpieTheme.floatingInk)
                .padding(.trailing, 13)
            line
            BottomMenuTextButton(title: "Stop") { session.cancel() }
                .padding(.trailing, 6)
        }
    }

    // MARK: - Result

    private var result: some View {
        HStack(spacing: 0) {
            BottomMenuButton(icon: .close, title: "Cancel", key: "Esc", isOn: true) { session.cancel() }
            Group {
                Text("Background")
                    .font(.system(size: FloatingMetrics.menuText))
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .padding(.leading, 4)
                    .padding(.trailing, 12)
                HStack(spacing: 10) {
                    swatch(.transparent)
                    swatch(.white)
                    swatch(.black)
                    if let hex = session.subjectColor { swatch(.color(hex: hex)) }
                }
                .padding(.trailing, 9)
                line
                BottomMenuTextButton(title: "Touch up") { session.touchUp() }
            }
            .opacity(session.isComparing ? 0.4 : 1)
            compare
            PillButton(title: session.edited == nil ? "Save copy" : "Save", key: "↩") { session.save() }
                .disabled(session.isSaving || session.isComparing)
                .padding(.leading, 5)
        }
        .padding(.horizontal, 6)
        .allowsHitTesting(!session.isSaving)
    }

    private func swatch(_ background: CutoutBackground) -> some View {
        let isChosen = background == session.background
        return Button { session.setBackground(background) } label: {
            Group {
                switch background {
                case .transparent: Checkers().clipShape(Circle())
                case .color(let hex): Circle().fill(Color(hex: hex))
                }
            }
            .overlay { Circle().strokeBorder(MagpieTheme.fg(0.16), lineWidth: 1) }
            .frame(width: 20, height: 20)
            .overlay {
                if isChosen { Circle().inset(by: -3).stroke(MagpieTheme.floatingInk, lineWidth: 2) }
            }
            .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .help(background.title)
        .accessibilityLabel(background.title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// Shows the original for as long as it is held.
    private var compare: some View {
        Text("Compare")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(MagpieTheme.floatingInk)
            .padding(.horizontal, 10)
            .frame(height: ControlMetrics.button)
            .background { if session.isComparing { Capsule().fill(ControlColor.fill) } }
            .frame(height: FloatingMetrics.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !session.isComparing { session.isComparing = true } }
                .onEnded { _ in session.isComparing = false })
            .help("Hold to see the original")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.isComparing.toggle() }
    }

    // MARK: - Touch up

    private var touchUp: some View {
        HStack(spacing: 0) {
            Segments(options: [("Keep", CutoutSession.Tool.keep), ("Erase", .erase)],
                     selection: Binding { session.tool } set: { session.setTool($0) })
            HStack(spacing: 12) {
                Circle().fill(MagpieTheme.floatingMuted).frame(width: 5, height: 5)
                StepSlider(name: "Brush size", value: $session.brush, range: 1...20, width: 88, showsValue: false)
                Circle().fill(MagpieTheme.floatingMuted).frame(width: 12, height: 12)
            }
            .padding(.horizontal, 13)
            line
            BottomMenuButton(icon: .undo, title: "Undo", key: "⌘Z", isOn: true) { session.undoStroke() }
                .disabled(!session.canUndo)
                .opacity(session.canUndo ? 1 : 0.3)
            PillButton(title: "Done", key: "↩") { session.done() }
                .disabled(session.isEmpty)
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        // The hint stands where they would.
        .environment(\.hidesMenuTooltips, true)
    }
}

/// The hint above the menu.
struct CutoutHint: View {
    let session: CutoutSession
    let undo: LibraryUndo

    var body: some View {
        ZStack {
            if undo.notice == nil, let hint = session.hint {
                HintPill(text: hint)
                    .id(hint)
                    .transition(.opacity)
            }
        }
        .animation(MagpieTheme.uiMotion, value: session.hint)
    }
}

/// What stands for "transparent".
private struct Checkers: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let side = size.width / 4
            for row in 0..<4 {
                for column in 0..<4 where (row + column).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)),
                                 with: .color(Color(white: 0.77)))
                }
            }
        }
    }
}
