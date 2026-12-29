//
//  DialogCard.swift
//  Magpie
//
//  The card of every dialog in the middle of the window (`.windowSheet`):
//  frosted glass, a title with ✕ at its right, groups lying on it.
//  (Cape → "Settings and dialogs, Golden Gate" → A1, A3, A4)
//

import SwiftUI

extension View {
    /// At most `width` wide, as tall as its content.
    func sheetCard(width: CGFloat, padding: CGFloat = 0) -> some View {
        let shape = RoundedRectangle(cornerRadius: DialogMetrics.radius, style: .continuous)
        return self
            .padding(padding)
            .frame(maxWidth: width)
            .clipShape(shape)
            .floatingSurface(shape, tint: FloatingMetrics.panelTint)
            .magpieColorScheme()
    }
}

/// The dialog's name, what can be done with all of it, and ✕.
struct DialogTitleBar<Actions: View>: View {
    let title: String
    /// Smaller over a dialog that is read, not used.
    var isCompact = false
    let onClose: () -> Void
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: isCompact ? 17 : 20, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            actions
            CloseButton(action: onClose)
        }
        .padding(.leading, isCompact ? 22 : 26)
        .padding(.trailing, 16)
        .frame(height: isCompact ? 52 : 58)
    }
}

extension DialogTitleBar where Actions == EmptyView {
    init(title: String, onClose: @escaping () -> Void) {
        self.init(title: title, onClose: onClose) { EmptyView() }
    }
}
