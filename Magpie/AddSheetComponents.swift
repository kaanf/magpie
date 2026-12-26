//
//  AddSheetComponents.swift
//  Magpie
//
//  Shared chrome for the "Add …" sheets (web link, code snippet, MCP server,
//  skill) so they all match the app's light/dark paper-card style — the same
//  look as New Collection / New Board and the floating menus — instead of the
//  old forced-dark HUD material. One place to tweak the sheet design.
//

import SwiftUI

// MARK: - Sheet card chrome

/// Aqua sheet body (design: Cape → "Golden Gate × Aqua" → 04): hangs from the
/// toolbar's lower edge, so the top corners are square and the bottom ones
/// round; a soft shade under the toolbar edge; a high drop shadow. Width
/// hugs to `width`; height hugs its content. Use `.sheetCard()`.
private struct SheetCard: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: 12,
            bottomTrailingRadius: 12, topTrailingRadius: 0,
            style: .continuous
        )
        content
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 18)
            .frame(width: width)
            .background(
                shape
                    .fill(MagpieTheme.adaptive(light: Color(white: 0.985), dark: Color(red: 34/255, green: 34/255, blue: 37/255)))
                    .overlay(alignment: .top) {
                        // Shade cast by the toolbar the sheet slides out from.
                        LinearGradient(colors: [Color.black.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 7)
                    }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(MagpieTheme.fg(0.16), lineWidth: 0.5))
            )
            .elevation(.high)
            .magpieColorScheme()
    }
}

extension View {
    /// Wraps a sheet's content in the Aqua sheet body (light/dark aware).
    func sheetCard(width: CGFloat = 460) -> some View {
        modifier(SheetCard(width: width))
    }
}

// MARK: - Header

/// Left-aligned bold title with an optional one-line explanation under it.
/// (`icon` is kept for call sites; Aqua sheets show no header icon.)
struct SheetHeader: View {
    var icon: String? = nil
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(MagpieTheme.ink)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(MagpieTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }
}

// MARK: - Field label

/// Small sentence-case caption above a field ("Name").
struct SheetFieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MagpieTheme.ink.opacity(0.78))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, -6)
    }
}

// MARK: - Field background

/// Aqua inset well behind sheet text fields and editors (see `AquaFieldBezel`).
struct SheetFieldBackground: View {
    var focused: Bool = false
    var invalid: Bool = false
    var cornerRadius: CGFloat = 6

    var body: some View {
        AquaFieldBezel(
            shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            focused: focused,
            invalid: invalid
        )
    }
}

extension View {
    /// Plain single-line text field styled for a sheet (Aqua inset well).
    func sheetField(focused: Bool = false) -> some View {
        self
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(MagpieTheme.ink)
            .padding(8)
            .background(SheetFieldBackground(focused: focused))
    }
}

// MARK: - Footer

/// Standard Cancel / primary action row at the bottom of a sheet. The primary
/// button can show a spinner (`isPrimaryLoading`) for sheets that do async work.
struct SheetFooter: View {
    var primaryTitle: String
    var primaryEnabled: Bool
    var isPrimaryLoading: Bool = false
    let onCancel: () -> Void
    let onPrimary: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var isDarkMode: Bool { colorScheme == .dark }

    var body: some View {
        HStack(spacing: 12) {
            Spacer()

            Button("Cancel", action: onCancel)
                .buttonStyle(.microAnimated)
                .font(.system(size: 12, weight: .medium))
                .aquaSecondaryInk()
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(AquaSecondary(shape: RoundedRectangle(cornerRadius: 7, style: .continuous)))

            Button(action: onPrimary) {
                Group {
                    if isPrimaryLoading {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text(primaryTitle)
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .sheetPrimaryFace(enabled: primaryEnabled)
            }
            .buttonStyle(.microAnimated)
            .disabled(!primaryEnabled || isPrimaryLoading)
        }
        .padding(.top, 4)
    }
}

extension View {
    /// Face of a sheet's primary button: blue Aqua gel when enabled, the grey
    /// lens (dimmed) when not. Same 7 pt rounded rect as the sheet's Cancel.
    func sheetPrimaryFace(enabled: Bool) -> some View {
        modifier(SheetPrimaryFace(enabled: enabled))
    }
}

private struct SheetPrimaryFace: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        if enabled {
            content
                .foregroundStyle(MagpieTheme.accentGlassInk)
                .aquaInk()
                .background(AquaGel(shape: shape))
        } else {
            content
                .aquaSecondaryInk()
                .opacity(0.5)
                .background(AquaSecondary(shape: shape).opacity(0.6))
        }
    }
}
