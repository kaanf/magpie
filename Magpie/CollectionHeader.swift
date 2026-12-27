//
//  CollectionHeader.swift
//  Magpie
//
//  The top of an open collection: its name, its design language and the export.
//  (Design: Cape → "Redesign flow" → 12.1, 13.1)
//

import SwiftUI

struct CollectionHeader: View {
    let title: String
    let count: String
    /// Colors of its design language; nil when it has none.
    let designColors: [String]?
    /// "Unassigned" is no real collection.
    let hasActions: Bool
    let onDesignLanguage: () -> Void
    let onExport: (ExportTarget) -> Void
    /// The bottom right corner of the export button, in the gallery's space.
    let onExportMenu: (CGPoint) -> Void

    @AppStorage("ai.defaultCLIAgent") private var defaultAgent = ""
    @State private var exportCorner = CGPoint.zero

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(MagpieTheme.floatingInk)
                    .lineLimit(1)
                Text(count)
                    .font(.system(size: 15))
                    .foregroundStyle(MagpieTheme.floatingMuted)
            }
            Spacer(minLength: 16)
            if hasActions {
                if let designColors {
                    PillButton(title: "Design language", colors: designColors, role: .raised, action: onDesignLanguage)
                } else {
                    PillButton(title: "Create design language", icon: .generate, role: .raised, action: onDesignLanguage)
                }
                exportButton
            }
        }
    }

    private var exportButton: some View {
        // Read here so the button follows Settings → Agents.
        let _ = defaultAgent
        let target = ExportTarget.preferred
        return SplitPillButton(title: target.exportTitle, menuTitle: "Other formats") {
            ExportTargetIcon(target: target, size: 16)
        } action: {
            onExport(target)
        } onMenu: {
            onExportMenu(exportCorner)
        }
        .onGeometryChange(for: CGPoint.self) { proxy in
            let frame = proxy.frame(in: .named("gallerySpace"))
            return CGPoint(x: frame.maxX, y: frame.maxY)
        } action: { exportCorner = $0 }
    }
}
