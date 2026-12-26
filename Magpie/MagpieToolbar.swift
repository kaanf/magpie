//
//  MagpieToolbar.swift
//  Magpie
//
//  The window's one toolbar and every control that sits in it — the single
//  source of truth for the Library, the asset viewer and boards. Screens only
//  arrange these pieces; they never draw their own toolbar buttons.
//
//    • `MagpieToolbar`        — the band (traffic lights, 56 pt, hairline) + row
//    • `.toolbarRowLayout()`  — the same row geometry without the band (panes)
//    • `ToolbarTitle`         — title + secondary line ("My Library · 12 of 48")
//    • `ToolbarIconButton`    — round Aqua lens with a glyph; pressed = grey
//    • `ToolbarTextButton`    — lens capsule with a label ("Library", "Share")
//    • `ToolbarPrimaryButton` — the blue gel (one per screen: "+ Add", "Export PNG")
//    • `ToolbarSegments` / `ToolbarSegment` — lens capsule split by etched
//      dividers (‹ ›, − 100% +, share · save)
//    • `ToolbarDivider`       — etched separator between groups
//
//  Every control is `ToolbarMetrics.control` (28 pt) tall. No divider next to
//  the traffic lights (owner decision).
//

import SwiftUI

enum ToolbarMetrics {
    /// Height of every toolbar control.
    static let control: CGFloat = 28
    /// Space between groups (around dividers).
    static let groupSpacing: CGFloat = 12
    /// Space between buttons inside one group.
    static let itemSpacing: CGFloat = 8
    /// Window edge → last control in macOS's toolbar: the same distance as
    /// the traffic lights have on the left.
    static let edgeMargin: CGFloat = 19
    /// Side padding of the row.
    static let sidePadding: CGFloat = 20
    /// Glyph size inside icon buttons and segments.
    static let glyph: CGFloat = 12.5
    /// Label size of text buttons.
    static let label: CGFloat = 13
}

// MARK: - Band + row

/// The window's toolbar: three slots — leading (after the traffic lights),
/// center (exactly centred in the window; dropped first when space runs out)
/// and trailing.
///
/// Two renderings of the same slots:
///  • default — our Golden Gate band with the real traffic lights in it;
///  • `-nativeToolbar YES` — macOS's own window toolbar. The window has ONE
///    toolbar, declared once at the root (`.magpieWindowToolbar(owner:)`):
///    every screen only publishes its slots (a preference, keyed by `owner`)
///    and the root shows the slots of the screen on top — switched at once,
///    even while the screen below is still fading out.
struct MagpieToolbar<Leading: View, Center: View, Trailing: View>: View {
    let owner: ToolbarOwner
    @ViewBuilder var leading: Leading
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing

    var body: some View {
        if NativeToolbarExperiment.isOn {
            nativeHost
        } else {
            customBand
        }
    }

    // Our band. The side slots get equal flexible widths so the center slot
    // sits in the exact middle; when it doesn't fit, it is dropped.
    private var customBand: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: ToolbarMetrics.groupSpacing) {
                leadingSlot.frame(maxWidth: .infinity, alignment: .leading)
                center
                trailingSlot.frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: ToolbarMetrics.groupSpacing) {
                leadingSlot
                Spacer(minLength: 16)
                trailingSlot
            }
        }
        .toolbarRowLayout(leadingLights: true)
        .background(band.ignoresSafeArea(edges: .top))
    }

    /// The band, melting into the content below. The viewer is see-through and
    /// lies over the library's band, so that one's melt serves both.
    private var band: some View {
        ToolbarBand()
            .overlay(alignment: .bottom) {
                if owner != .detail { ToolbarMelt() }
            }
    }

    private var leadingSlot: some View {
        HStack(spacing: ToolbarMetrics.groupSpacing) { leading }
    }

    private var trailingSlot: some View {
        HStack(spacing: ToolbarMetrics.groupSpacing) { trailing }
    }

    // macOS's toolbar lives in the title bar; this keeps the content clear of
    // it, paints our band behind it, and hands the slots to the root.
    private var nativeHost: some View {
        NativeToolbarClearance(owner: owner)
            .frame(maxWidth: .infinity)
            .background(band.ignoresSafeArea(edges: .top))
            .preference(key: NativeToolbarSlotsKey.self, value: [owner: NativeToolbarSlots(
                leading: AnyView(leadingSlot),
                center: Center.self == EmptyView.self ? nil : AnyView(center),
                trailing: AnyView(trailingSlot)
            )])
    }
}

/// Which screen a toolbar belongs to.
enum ToolbarOwner: Hashable {
    case library, detail, board
}

struct NativeToolbarSlots {
    let leading: AnyView
    let center: AnyView?
    let trailing: AnyView
}

private struct NativeToolbarSlotsKey: PreferenceKey {
    static var defaultValue: [ToolbarOwner: NativeToolbarSlots] = [:]
    static func reduce(value: inout [ToolbarOwner: NativeToolbarSlots], nextValue: () -> [ToolbarOwner: NativeToolbarSlots]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// The window's one macOS toolbar (`-nativeToolbar YES`): shows the slots
    /// published by `owner`'s `MagpieToolbar`. Apply once, at the root.
    func magpieWindowToolbar(owner: ToolbarOwner) -> some View {
        modifier(MagpieWindowToolbar(owner: owner))
    }
}

private struct MagpieWindowToolbar: ViewModifier {
    let owner: ToolbarOwner
    @State private var memory = SlotMemory()

    /// The last slots shown. A closing screen stops publishing its slots a few
    /// frames before the next owner takes over; without this the toolbar
    /// flashed empty in between.
    private final class SlotMemory {
        var last: (owner: ToolbarOwner, slots: NativeToolbarSlots)?

        func slots(for owner: ToolbarOwner, in all: [ToolbarOwner: NativeToolbarSlots]) -> NativeToolbarSlots? {
            if let slots = all[owner] { last = (owner, slots) }
            return last?.owner == owner ? last?.slots : nil
        }
    }

    func body(content: Content) -> some View {
        if NativeToolbarExperiment.isOn {
            content.backgroundPreferenceValue(NativeToolbarSlotsKey.self) { all in
                NativeWindowToolbar(slots: memory.slots(for: owner, in: all))
            }
        } else {
            content
        }
    }
}

private struct NativeWindowToolbar: View {
    let slots: NativeToolbarSlots?

    var body: some View {
        Color.clear
            .toolbar {
                if let slots {
                    ToolbarItem(placement: .navigation) { slots.leading.padding(.vertical, 10) }
                        .withoutToolbarGlass()
                    if let center = slots.center {
                        ToolbarItem(placement: .principal) { center.padding(NativeToolbarExperiment.glowRoom) }
                            .withoutToolbarGlass()
                    } else if #available(macOS 26.0, *) {
                        // No centred item: push the trailing slot to the edge.
                        ToolbarSpacer(.flexible)
                    }
                    // `.automatic` = trailing edge on macOS (`.primaryAction`
                    // would sit at the leading edge).
                    ToolbarItem(placement: .automatic) { slots.trailing.padding(NativeToolbarExperiment.glowRoom) }
                        .withoutToolbarGlass()
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

// MARK: - Window inspector (macOS toolbar mode)

/// The window's one inspector column (`-nativeToolbar YES`). macOS splits the
/// window toolbar around it: the screen's actions over the content, the
/// inspector's own toggle over the inspector column. Lives at the root, next
/// to the window toolbar, so it follows the screen on top at once.
struct WindowInspector<Detail: View, Board: View>: ViewModifier {
    @Binding var isPresented: Bool
    /// Whose content the column shows (kept while it collapses).
    let owner: ToolbarOwner
    @ViewBuilder let detail: () -> Detail
    @ViewBuilder let board: () -> Board

    func body(content: Content) -> some View {
        if NativeToolbarExperiment.isOn {
            content.inspector(isPresented: $isPresented) {
                switch owner {
                case .board: board()
                default: detail()
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// The inspector's toggle, in the inspector column's own toolbar section,
    /// anchored to its trailing edge (macOS keeps it there while collapsed).
    /// `visible: false` while no screen with an inspector is on top.
    func windowInspectorToggle<T: View>(visible: Bool, @ViewBuilder _ toggle: () -> T) -> some View {
        let toggle = toggle()
        return self.toolbar {
            if visible {
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.flexible)
                }
                ToolbarItem(placement: .automatic) {
                    toggle
                        .padding(.vertical, 10)
                        // macOS's own margin is ~8.5 pt here (measured).
                        .padding(.trailing, ToolbarMetrics.edgeMargin - 8.5)
                }
                .withoutToolbarGlass()
            }
        }
    }
}

/// Lets the window inspector's board Library panel add images to the open
/// board (the board registers its `add` when it appears).
final class BoardPanelBridge {
    var add: ([AssetItem]) -> Void = { _ in }
}

/// Keeps content clear of macOS's toolbar. The library and the board are laid
/// out below it already; only the viewer runs under it and reserves the room.
/// Fixed per screen on purpose: it used to be measured (`minY` in a
/// GeometryReader), and SwiftUI dropped the last update while a page settled —
/// Boards and Collections kept a 42 pt empty strip under the toolbar.
private struct NativeToolbarClearance: View {
    let owner: ToolbarOwner

    var body: some View {
        Color.clear
            .frame(height: owner == .detail ? WindowChrome.shared.toolbarHeight : 0)
    }
}

extension MagpieToolbar where Center == EmptyView {
    /// A toolbar without a centred item.
    init(owner: ToolbarOwner, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.owner = owner
        self.leading = leading()
        self.center = EmptyView()
        self.trailing = trailing()
    }
}

extension View {
    /// The toolbar row's geometry (height, vertical placement inside the band,
    /// side padding). `leadingLights` keeps clear of the traffic lights.
    func toolbarRowLayout(leadingLights: Bool, sidePadding: CGFloat = ToolbarMetrics.sidePadding) -> some View {
        self
            .frame(height: WindowChrome.rowHeight)
            .padding(.horizontal, sidePadding)
            .padding(.leading, leadingLights ? WindowChrome.shared.lightsInset : 0)
            .padding(.top, WindowChrome.shared.toolbarRowTop)
            .padding(.bottom, WindowChrome.bandHeight - WindowChrome.rowHeight - WindowChrome.shared.toolbarRowTop)
    }
}

// MARK: - Title

/// Title + secondary line. The title can be any view (e.g. an editable field).
struct ToolbarTitle<Title: View>: View {
    let subtitle: String
    @ViewBuilder var title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            title
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(MagpieTheme.fg(0.92))
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(MagpieTheme.gray(0.55))
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

extension ToolbarTitle where Title == Text {
    init(_ title: String, subtitle: String) {
        self.subtitle = subtitle
        self.title = Text(title)
    }
}

// MARK: - Buttons

/// Round Aqua lens with a glyph. `pressed` = sunk-in grey (state is on).
struct ToolbarIconButton: View {
    let icon: String
    let help: String
    var pressed: Bool = false
    var badge: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ToolbarIconFace(icon: icon, pressed: pressed, badge: badge)
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .help(help)
    }
}

/// The face of `ToolbarIconButton`, for hosts that bring their own button
/// (`ShareLink`, `Menu`).
struct ToolbarIconFace: View {
    let icon: String
    var pressed: Bool = false
    var badge: Int = 0

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: ToolbarMetrics.glyph, weight: .medium))
            .aquaSecondaryInk()
            .frame(width: ToolbarMetrics.control, height: ToolbarMetrics.control)
            .background {
                if pressed {
                    AquaPressed(shape: Circle())
                } else {
                    AquaSecondary(shape: Circle())
                }
            }
            .overlay(alignment: .topTrailing) {
                if badge > 0 {
                    // Glossy Mail-style count badge.
                    Text("\(badge)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 14, minHeight: 14)
                        .background(AquaBead(color: Color(red: 0.89, green: 0.22, blue: 0.17), size: 14))
                        .offset(x: 4, y: -3)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(MagpieTheme.microMotion, value: badge)
            .contentShape(Circle())
    }
}

/// Lens capsule with a label (and optional leading glyph).
struct ToolbarTextButton: View {
    let title: String
    var icon: String? = nil
    let help: String
    var pressed: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                }
                Text(title).font(.system(size: ToolbarMetrics.label, weight: .semibold))
            }
            .aquaSecondaryInk()
            .padding(.horizontal, 14)
            .frame(height: ToolbarMetrics.control)
            .background {
                if pressed {
                    AquaPressed(shape: Capsule())
                } else {
                    AquaSecondary(shape: Capsule())
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .help(help)
    }
}

/// The blue gel: the screen's one primary action.
struct ToolbarPrimaryButton: View {
    let title: String
    let icon: String
    let help: String
    /// Rotation of the glyph (the "+" turns into "×" while its menu is open).
    var iconRotation: Double = 0
    /// Fixed width, for a button whose title changes in place.
    var width: CGFloat? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .rotationEffect(.degrees(iconRotation))
                Text(title)
                    .font(.system(size: ToolbarMetrics.label, weight: .semibold))
            }
            .foregroundStyle(MagpieTheme.accentGlassInk)
            .aquaInk()
            .padding(.leading, 13)
            .padding(.trailing, 15)
            .frame(width: width, height: ToolbarMetrics.control)
            .background(AccentGlassCapsule())
            .contentShape(Capsule())
            .animation(MagpieTheme.menuMotion, value: iconRotation)
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .help(help)
    }
}

// MARK: - Native toolbar experiment

/// Experiment: macOS's own toolbar instead of the custom Golden Gate band.
/// Launch with `-nativeToolbar YES` (read once at launch).
/// macOS's own window toolbar is the default (owner's decision). The custom
/// band is kept as a fallback: launch with `-nativeToolbar NO`.
enum NativeToolbarExperiment {
    static let isOn = UserDefaults.standard.object(forKey: "nativeToolbar") == nil
        || UserDefaults.standard.bool(forKey: "nativeToolbar")

    /// macOS clips every toolbar item to its bounds: room for the gel's glow.
    /// Equal top and bottom, or the item sits off the row's centre line.
    static let glowRoom = EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14)
}

extension ToolbarContent {
    /// Drops the system's Liquid Glass capsule behind a toolbar item (macOS 26+)
    /// so the item can draw its own Aqua control.
    @ToolbarContentBuilder
    func withoutToolbarGlass() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

// MARK: - Band surface

/// The window's one toolbar surface: the app's own background color, flat and
/// without a line under it (owner's decision): see `ToolbarMelt`. Opaque, not clear: the board's
/// items pass under it, and it stands still while screens fade below it.
struct ToolbarBand: View {
    var body: some View {
        MagpieTheme.viewerBackground
            .allowsHitTesting(false)
    }
}

/// Right under the band: starts as exactly the band's color and eases to clear,
/// so cards dissolve into the toolbar and no edge shows (owner's decision).
/// Not a `.shadow`: that one is already half faded where the band ends.
private struct ToolbarMelt: View {
    /// The room a page leaves above its content: at rest nothing is covered.
    private static let height: CGFloat = ScrollEdgeFade.topHeight

    /// 1 − smoothstep: flat at both ends, so neither end reads as a line.
    private static let stops: [Gradient.Stop] = (0...12).map { i in
        let t = Double(i) / 12
        return .init(color: MagpieTheme.viewerBackground.opacity(1 - t * t * (3 - 2 * t)), location: CGFloat(t))
    }

    var body: some View {
        LinearGradient(stops: Self.stops, startPoint: .top, endPoint: .bottom)
            .frame(height: Self.height)
            .offset(y: Self.height)
            .allowsHitTesting(false)
    }
}

// MARK: - Segments

/// One lens capsule holding `ToolbarSegment`s; put `ToolbarDivider.segment`
/// between them.
struct ToolbarSegments<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .frame(height: ToolbarMetrics.control)
            .clipShape(Capsule())
            .background(AquaSecondary(shape: Capsule()))
    }
}

struct ToolbarSegment: View {
    var icon: String? = nil
    var label: String? = nil
    var width: CGFloat = 32
    var enabled: Bool = true
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ToolbarSegmentFace(icon: icon, label: label, width: width, enabled: enabled)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!enabled)
        .help(help)
    }
}

/// The face of a segment, for hosts that bring their own button (`ShareLink`).
struct ToolbarSegmentFace: View {
    var icon: String? = nil
    var label: String? = nil
    var width: CGFloat = 32
    var enabled: Bool = true

    var body: some View {
        Group {
            if let label {
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .aquaSecondaryInk()
        .opacity(enabled ? 1 : 0.35)
        .frame(width: width, height: ToolbarMetrics.control)
        .contentShape(Rectangle())
    }
}

// MARK: - Divider

/// Etched separator between toolbar groups.
struct ToolbarDivider: View {
    var body: some View {
        EtchedDivider(vertical: true, length: 18)
    }

    /// Full-height divider between segments inside `ToolbarSegments`.
    static var segment: some View { EtchedDivider(vertical: true) }
}
