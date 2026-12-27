//
//  AquaKit.swift
//  Magpie
//
//  What boards still use of the "Golden Gate × Aqua" look (design: Cape →
//  Magpie → "Golden Gate × Aqua"): `AquaSecondary` (ContentView.swift),
//  `AquaPressed`, `AquaFieldBezel`, `AquaBead`, `EtchedDivider`. Everything else
//  takes its controls from Components/.
//

import SwiftUI

// MARK: - Pressed (neutral selected state)

/// A control face pushed into the surface: darker grey, shaded from the top.
/// Used for selected segments, toggled tool buttons and an open popover's button.
struct AquaPressed<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        shape
            .fill(
                LinearGradient(
                    stops: dark
                        ? [.init(color: Color(white: 0.13), location: 0),
                           .init(color: Color(white: 0.17), location: 1)]
                        : [.init(color: Color(white: 0.725), location: 0),
                           .init(color: Color(white: 0.81), location: 0.6),
                           .init(color: Color(white: 0.85), location: 1)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .shadow(.inner(color: .black.opacity(dark ? 0.6 : 0.32), radius: 1.5, y: 1.5))
            )
            .overlay(shape.strokeBorder(Color.black.opacity(dark ? 0.5 : 0.3), lineWidth: 0.5))
            .flattened(margin: 0)
    }
}

// MARK: - Text field bezel

/// Aqua inset text well: white (graphite in dark) fill, dark inner shadow under
/// the top edge, grey rim; a blue rim + soft blue glow while focused.
struct AquaFieldBezel<S: InsettableShape>: View {
    let shape: S
    var focused: Bool = false
    var invalid: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let rim: Color = invalid
            ? Color(red: 0.86, green: 0.22, blue: 0.2).opacity(0.8)
            : focused
                ? MagpieTheme.accent.opacity(0.85)
                : (dark ? Color.white.opacity(0.14) : Color.black.opacity(0.3))
        ZStack {
            shape.fill(
                (dark ? Color(white: 0.08) : Color.white)
                    .shadow(.inner(color: .black.opacity(dark ? 0.6 : 0.16), radius: 1.2, y: 1.5))
            )
            shape.strokeBorder(rim, lineWidth: focused || invalid ? 1 : 0.5)
        }
        .background(
            // Focus glow just outside the rim.
            shape.inset(by: -1.75)
                .stroke(MagpieTheme.accent.opacity(focused ? (dark ? 0.5 : 0.38) : 0), lineWidth: 3.5)
        )
        .flattened(margin: 4)
        .animation(MagpieTheme.microMotion, value: focused)
    }
}

// MARK: - Etched divider

/// Classic Aqua separator: a dark line with a light line beside it, so it reads
/// as cut into the surface rather than drawn on it.
struct EtchedDivider: View {
    var vertical: Bool = false
    var length: CGFloat? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let shade = Color.black.opacity(dark ? 0.55 : 0.14)
        let light = Color.white.opacity(dark ? 0.07 : 0.9)
        Group {
            if vertical {
                HStack(spacing: 0) {
                    Rectangle().fill(shade).frame(width: 1)
                    Rectangle().fill(light).frame(width: 1)
                }
                .frame(height: length)
            } else {
                VStack(spacing: 0) {
                    Rectangle().fill(shade).frame(height: 1)
                    Rectangle().fill(light).frame(height: 1)
                }
                .frame(width: length)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Bead (color swatch)

/// A glossy color bead: the swatch with a white reflection on its upper half,
/// a light pooling at the bottom and a thin dark rim.
struct AquaBead: View {
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        ZStack(alignment: .top) {
            Circle().fill(color)
            // Light kept small and thin so the swatch reads as its true
            // colour (a 90 % white gloss over half the bead washed it out).
            Circle().fill(
                RadialGradient(
                    colors: [Color.white.opacity(0.16), .clear],
                    center: .bottom,
                    startRadius: 0,
                    endRadius: size * 0.5
                )
            )
            Ellipse()
                .fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.56, height: size * 0.34)
                .padding(.top, size * 0.08)
            Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.25), radius: 0.75, y: 1)
        .flattened(margin: 3)
    }
}
