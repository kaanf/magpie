//
//  ShortcutsSheet.swift
//  Magpie
//
//  ⌘K / Help → Keyboard Shortcuts: every key and trackpad gesture on one page.
//  Gestures come with a small looping picture of two fingers on a trackpad.
//  List only what works today.
//

import SwiftUI

struct ShortcutsSheet: View {
    @Environment(\.sheetDismiss) private var dismiss
    @AppStorage("screenshotHotKeyEnabled") private var screenshotOn = true
    @AppStorage("screenshotHotKeyDisplay") private var screenshotKeys = "⌘⇧7"
    @State private var contentHeight: CGFloat = 400

    private struct Row: Identifiable {
        let keys: [String]
        let title: String
        var id: String { title }
        init(_ title: String, _ keys: String...) { self.title = title; self.keys = keys }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: "Keyboard Shortcuts")

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    gestures
                    EtchedDivider()
                    HStack(alignment: .top, spacing: 32) {
                        VStack(alignment: .leading, spacing: 18) {
                            section("Library", [
                                Row("Select a card", "← ↑ ↓ →"),
                                Row("Select several", "⌘ click", "⇧ click"),
                                Row("Select all", "⌘A"),
                                Row("Preview", "Space"),
                                Row("Open", "↩"),
                                Row("Copy", "⌘C"),
                                Row("Move to Trash", "⌘⌫"),
                                Row("Undo", "⌘Z"),
                                Row("Clear selection", "Esc"),
                                Row("To an app or a collection", "drag"),
                            ])
                            section("Open image", [
                                Row("Previous, next", "←", "→"),
                                Row("Move to Trash", "⌘⌫"),
                                Row("Close", "Esc"),
                            ])
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            section("Anywhere", general)
                            section("Boards", [
                                Row("Select tool", "V"),
                                Row("Rectangle, ellipse, triangle", "R", "E", "Y"),
                                Row("Line, arrow, elbow", "L", "A", "B"),
                                Row("Delete item", "⌫"),
                                Row("Undo, redo", "⌘Z", "⇧⌘Z"),
                            ])
                        }
                    }
                }
                .padding(.bottom, 2)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            // As tall as its content, or scrolls in a short window.
            .frame(maxHeight: contentHeight)

            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Text("Done")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .sheetPrimaryFace(enabled: true)
                }
                .buttonStyle(.microAnimated)
            }
        }
        .sheetCard(width: 660)
        .padding(.bottom, 20)
    }

    private var general: [Row] {
        var rows = [
            Row("Library, Collections, Boards", "⌘1", "⌘2", "⌘3"),
            Row("Back to Collections", "⌘←"),
            Row("Search", "⌘F"),
            Row("Add or create", "⌘N"),
            Row("Paste into the library", "⌘V"),
            Row("Interface size", ZoomInKey.label, "⌘−", "⌘0"),
            Row("Settings", "⌘,"),
            Row("This list", "⌘K"),
        ]
        if screenshotOn { rows.insert(Row("Save a screenshot, from any app", screenshotKeys), at: 5) }
        return rows
    }

    private var gestures: some View {
        HStack(alignment: .top, spacing: 12) {
            GestureTile(motion: .pinch, title: "Pinch", detail: "Library: columns\nImage and board: zoom")
            GestureTile(motion: .scroll, title: "Two-finger scroll", detail: "Library: scroll\nBoard: move around")
            GestureTile(motion: .doubleClick, title: "Double-click", detail: "Image: zoom in and out")
        }
    }

    private func section(_ title: String, _ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MagpieTheme.mutedInk)
            ForEach(rows) { row in
                HStack(spacing: 4) {
                    Text(row.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(MagpieTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ForEach(row.keys, id: \.self) { KeyCap(text: $0) }
                }
                .frame(height: 20)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(MagpieTheme.ink.opacity(0.85))
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 20)
            .background(AquaSecondary(shape: RoundedRectangle(cornerRadius: 5, style: .continuous)))
    }
}

/// A trackpad with the fingers doing the gesture, over and over.
private struct GestureTile: View {
    enum Motion { case pinch, scroll, doubleClick }

    let motion: Motion
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            pad
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(MagpieTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var pad: some View {
        if MotionPreference.isReduced {
            canvas(at: motion == .doubleClick ? 0 : 0.35)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                canvas(at: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4)
            }
        }
    }

    private func canvas(at time: Double) -> some View {
        Canvas { context, size in
            let ink = GraphicsContext.Shading.color(MagpieTheme.fg(0.6))
            func finger(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat = 4.5) {
                context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: ink)
            }
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            // Out and back, easing at both ends.
            let wave = CGFloat((1 - cos(time * 2 * .pi)) / 2)
            switch motion {
            case .pinch:
                let d = 5 + 7 * wave
                finger(mid.x - d, mid.y + d * 0.7)
                finger(mid.x + d, mid.y - d * 0.7)
            case .scroll:
                let y = mid.y + 7 - 14 * wave
                finger(mid.x - 6, y)
                finger(mid.x + 6, y)
            case .doubleClick:
                let pressed = (0.10...0.18).contains(time) || (0.28...0.36).contains(time)
                finger(mid.x, mid.y, pressed ? 6.5 : 4.5)
            }
        }
        .frame(width: 54, height: 38)
        .background(AquaFieldBezel(shape: RoundedRectangle(cornerRadius: 7, style: .continuous)))
    }
}
