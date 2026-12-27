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

/// The card every dialog has: at most `width` wide, as tall as its content.
private struct SheetCard: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(22)
            .frame(maxWidth: width)
            .floatingSurface(RoundedRectangle(cornerRadius: FloatingMetrics.panelRadius, style: .continuous), isSolid: true)
            .magpieColorScheme()
    }
}

extension View {
    /// Wraps a sheet's content in the card every dialog has.
    func sheetCard(width: CGFloat = 440) -> some View {
        modifier(SheetCard(width: width))
    }
}

// MARK: - Header

/// Left-aligned bold title with an optional one-line explanation under it.
struct SheetHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MagpieTheme.ink)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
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

/// Cancel and the main button at the bottom of a sheet. The main one can show a
/// spinner (`isPrimaryLoading`) for sheets that do async work.
struct SheetFooter: View {
    var primaryTitle: String
    var primaryEnabled = true
    var isPrimaryLoading = false
    let onCancel: () -> Void
    let onPrimary: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            SheetButton(title: "Cancel", role: .secondary, action: onCancel)
            SheetButton(title: primaryTitle, role: .primary, isBusy: isPrimaryLoading, action: onPrimary)
                .disabled(!primaryEnabled || isPrimaryLoading)
        }
        .padding(.top, 4)
    }
}

/// The one button of dialogs: the blue Aqua gel for the main action, the grey
/// lens for the ones beside it.
struct SheetButton: View {
    let title: String
    let role: PillButton.Role
    var isBusy = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            label
                .opacity(isEnabled || isBusy ? 1 : 0.35)
                .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
    }

    @ViewBuilder
    private var label: some View {
        let text = Text(title)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .opacity(isBusy ? 0 : 1)
            .overlay { if isBusy { ProgressView().controlSize(.mini) } }
            .padding(.horizontal, 16)
            .frame(height: 32)
        switch role {
        case .primary:
            text.foregroundStyle(MagpieTheme.accentGlassInk).aquaInk().background(AquaGel(shape: Capsule()))
        case .secondary:
            text.aquaSecondaryInk().background(AquaSecondary(shape: Capsule()))
        }
    }
}
