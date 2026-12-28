//
//  InspectorVariations.swift
//  Magpie
//
//  The open picture's original and its variations side by side, and the ones
//  still being made. (Design: Cape → "Redesign flow" → 11.3, 11.4)
//

import SwiftUI
import SwiftData

struct InspectorVariations: View {
    let asset: AssetItem
    let maker: VariationMaker
    let onOpen: (AssetItem) -> Void

    @Query private var family: [AssetItem]

    private static let tile = CGSize(width: 77, height: 52)
    private static let radius: CGFloat = 5
    /// Room for the frame around the open one.
    private static let ring: CGFloat = 4

    init(asset: AssetItem, maker: VariationMaker, onOpen: @escaping (AssetItem) -> Void) {
        self.asset = asset
        self.maker = maker
        self.onOpen = onOpen
        let id = asset.familyID
        let original: UUID? = id
        _family = Query(filter: #Predicate { ($0.id == id || $0.variationOf == original) && !$0.isTrash }, sort: \.dateAdded)
    }

    var body: some View {
        let job = maker.jobs[asset.familyID]
        let members = family.filter { !$0.isDeleted }
        let made = members.count { $0.variationOf != nil }
        let hasCutouts = members.contains { $0.cutoutBackground != nil }
        if job != nil || made > 0 && members.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(job.map { $0.count == 1 ? "Making 1 variation…" : "Making \($0.count) variations…" } ?? (hasCutouts ? "Versions" : "Variations"))
                        .fontWeight(.medium)
                    Spacer()
                    if job != nil {
                        TextButton(title: "Stop", size: InspectorStyle.text) { maker.stop(asset) }
                    } else {
                        Text("\(made)").foregroundStyle(InspectorStyle.muted)
                    }
                }
                .padding(.top, 10)
                tiles(members, hasNames: hasCutouts, pending: job.map { $0.count - $0.finished } ?? 0)
                    .padding(.top, 8 - Self.ring)
                    .padding(.bottom, 12 - Self.ring)
                    .padding(.horizontal, -Self.ring)
            }
            .inspectorBox()
        }
    }

    private func name(of member: AssetItem) -> String {
        member.cutoutBackground != nil ? "Cutout" : member.variationOf == nil ? "Original" : "Variation"
    }

    private func tiles(_ members: [AssetItem], hasNames: Bool, pending: Int) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(members) { member in
                        Button { onOpen(member) } label: {
                            VStack(spacing: 8) {
                                tile(member)
                                if hasNames {
                                    Text(name(of: member))
                                        .foregroundStyle(member.id == asset.id ? MagpieTheme.floatingInk : InspectorStyle.muted)
                                }
                            }
                        }
                            .buttonStyle(.plain)
                            .focusable(false)
                            .help(name(of: member))
                            .accessibilityLabel(name(of: member))
                            .accessibilityAddTraits(member.id == asset.id ? .isSelected : [])
                            .id(member.id)
                    }
                    ForEach(0..<pending, id: \.self) { loadingTile.id("pending \($0)") }
                }
                .padding(Self.ring)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: asset.id, initial: true) { _, id in scroll.scrollTo(id) }
            // Just started: show where the new ones will be.
            .onChange(of: pending) { old, new in
                guard old == 0, new > 0 else { return }
                withAnimation(MagpieTheme.uiMotion) { scroll.scrollTo("pending \(new - 1)", anchor: .trailing) }
            }
        }
    }

    private func tile(_ member: AssetItem) -> some View {
        picture(member)
            .overlay {
                if member.id == asset.id {
                    RoundedRectangle(cornerRadius: Self.radius + Self.ring, style: .continuous)
                        .inset(by: -Self.ring)
                        .strokeBorder(MagpieTheme.selectionFrame, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
    }

    private func picture(_ member: AssetItem) -> some View {
        TilePicture(path: member.relativeFilePath, isWhole: member.cutoutBackground == CutoutBackground.transparent.stored)
            .frame(width: Self.tile.width, height: Self.tile.height)
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }

    private var loadingTile: some View {
        TilePicture(path: asset.relativeFilePath)
            .frame(width: Self.tile.width, height: Self.tile.height)
            .blur(radius: 9, opaque: true)
            .overlay { Shimmer(color: .white.opacity(0.6)) }
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .accessibilityLabel("Being made")
    }
}

/// Always the small size: `CachedImageView` takes the full image when the viewer
/// has just loaded it, which looks jagged this small.
private struct TilePicture: View {
    let path: String
    /// A cutout: all of it, on a plain ground.
    var isWhole = false
    @State private var image: NSImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image, isWhole {
                    MagpieTheme.raised
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(4)
                } else if let image {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                } else {
                    MagpieTheme.fg(0.06)
                }
            }
            .task(id: path) {
                image = await ImageCache.shared.thumbnail(for: path, maxSize: 400)
            }
    }
}
