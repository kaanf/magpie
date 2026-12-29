//
//  MenuStretch.swift
//  Magpie
//
//  The bottom menu changing its width like a liquid: its two ends are pulled
//  apart, the middle gets thin for a moment and fills up again. The old icons
//  leave with the ends, the new ones come with the edge of the glass. Closing
//  goes back the way it came. (Chosen by the owner: design/menu-motion, 2.)
//
//  Here is the shape of the movement (`MenuStretch`: where everything is at one
//  moment), what is on its way (`MenuChange`) and what the menu's content tells
//  about itself (`menuPiece`, `menuText`). MenuStage plays it.
//

import SwiftUI

/// One change of the menu's width, at any moment of it.
nonisolated struct MenuStretch: Sendable {
    /// From the icons to a field; false on the way back.
    var opens: Bool
    /// Width of the narrow content; the other one's is wider.
    var small: CGFloat
    var large: CGFloat
    /// Of the glass. `from` differs from the content's when it was turned round.
    var from: CGFloat
    var to: CGFloat
    /// How thin it still was when it was turned round.
    var startPull: CGFloat = 0

    private static let depth: CGFloat = 0.30
    private static let blur: CGFloat = 6

    struct Look {
        var opacity: CGFloat = 1
        var blur: CGFloat = 0
        var offset: CGFloat = 0
        var scale: CGFloat = 1
    }

    /// `progress` runs from 0 to 1 and may go beyond: the glass overshoots.
    func width(at progress: CGFloat) -> CGFloat { from + (to - from) * progress }

    /// 0 = the narrow menu, 1 = the wide one.
    private func openness(_ progress: CGFloat) -> CGFloat { opens ? progress : 1 - progress }

    /// How much of its height the middle has lost.
    func pull(at progress: CGFloat) -> CGFloat {
        max(Self.pull(at: progress, distance: large - small), startPull * (1 - Self.smooth(progress * 2)))
    }

    /// The same for any change of width, by the points it covers.
    static func pull(at progress: CGFloat, distance: CGFloat) -> CGFloat {
        depth * sin(.pi * min(max(progress, 0), 1)) * min(abs(distance) / 200, 1)
    }

    func outline(at progress: CGFloat, height: CGFloat) -> CGPath {
        Self.outline(width: width(at: progress), height: height, pull: pull(at: progress))
    }

    /// Around its centre. Always the same number of points, so that Core
    /// Animation can go from one to the next.
    static func outline(width: CGFloat, height: CGFloat, pull: CGFloat) -> CGPath {
        // What the middle loses swells the ends a little.
        let radius = height / 2 + pull * 6
        let straight = max(width / 2 - radius, 0)
        var upper: [CGPoint] = []
        let round = 16, flat = 32
        for i in 0...round {
            let angle = CGFloat.pi * (1 - CGFloat(i) / CGFloat(round) / 2)
            upper.append(CGPoint(x: -straight + cos(angle) * radius, y: sin(angle) * radius))
        }
        for i in 1..<flat { upper.append(CGPoint(x: -straight + 2 * straight * CGFloat(i) / CGFloat(flat), y: radius)) }
        for i in 0...round {
            let angle = CGFloat.pi / 2 * (1 - CGFloat(i) / CGFloat(round))
            upper.append(CGPoint(x: straight + cos(angle) * radius, y: sin(angle) * radius))
        }
        upper = upper.map { point in
            let wave = cos(.pi * min(max(point.x / max(width, 1), -0.5), 0.5))
            return CGPoint(x: point.x, y: point.y * (1 - pull * wave * wave))
        }
        let path = CGMutablePath()
        path.addLines(between: upper + upper.reversed().map { CGPoint(x: $0.x, y: -$0.y) })
        path.closeSubpath()
        return path
    }

    /// `x`: the piece's place, from the menu's centre.
    func look(at progress: CGFloat, x: CGFloat, isText: Bool, isLeaving: Bool) -> Look {
        let open = openness(progress)
        let edge = width(at: progress)
        if isLeaving == opens {
            // The narrow menu's icons: with the ends, to both sides.
            let gone = Self.smooth((open - 0.05) / 0.45)
            return Look(opacity: 1 - gone, blur: Self.blur * gone,
                        offset: (x < 0 ? -1 : 1) * (edge - small) / 2 * 0.7, scale: 1 - 0.15 * gone)
        }
        let there = Self.smooth((open - 0.4) / 0.52)
        // What stands at an end keeps its distance from it. The text comes with
        // the icon before it, but never goes beyond its place: there the real
        // field takes over.
        let missing = (large - edge) / 2
        return Look(opacity: there, blur: Self.blur * (1 - there), offset: isText ? max(missing, 0) : (x < 0 ? missing : -missing))
    }

    static func smooth(_ value: CGFloat) -> CGFloat {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// What the bottom menu shows.
enum MenuContent: Equatable {
    case places, search, viewer, actions, dropSpots, create
    /// Buttons of the dialog with this `MenuDialog.id`.
    case dialog(String)

    var isField: Bool { self == .search || self == .create }
}

/// Remembers what the menu showed before. A plain object, written while the
/// menu's body runs: what is leaving can no longer be asked for its look.
final class MenuChange {
    struct State {
        var content: MenuContent
        var view: AnyView
        /// Everything its picture depends on besides the text: a picture taken
        /// earlier is good only for the same look.
        var look: String
        /// Of its text field.
        var text = ""
    }

    private(set) var now: State?
    private(set) var before: State?
    /// Counts the changes.
    private(set) var run = 0
    /// The stage plays the last change with pictures; in the others SwiftUI
    /// stretches the menu and cross-fades its content.
    private(set) var isStaged = false
    /// What the menu may turn into from here, with nothing typed yet.
    private(set) var upcoming: () -> [State] = { [] }
    /// The stage takes the pictures for the next change ahead of time.
    var onNewLook: () -> Void = {}

    func update(to state: State, upcoming: @escaping () -> [State]) {
        self.upcoming = upcoming
        let content = state.content
        guard let now, now.content != content else {
            let isNew = now?.look != state.look
            let text = now?.text ?? state.text
            now = state
            now?.text = text
            if isNew { onNewLook() }
            return
        }
        before = now
        self.now = state
        run += 1
        isStaged = !MotionPreference.isReduced && Self.isStaged(from: now.content, to: content)
    }

    /// The glass follows this change like a liquid. Not to and from an open
    /// asset: there the menu also moves to another place.
    var isLiquid: Bool {
        guard let before, let now, !MotionPreference.isReduced else { return false }
        return before.content != .viewer && now.content != .viewer
    }

    func typed(_ text: String) {
        guard now?.text != text else { return }
        now?.text = text
        onNewLook()
    }

    private static func isStaged(from old: MenuContent, to new: MenuContent) -> Bool {
        func pair(_ field: MenuContent, _ other: MenuContent) -> Bool {
            field.isField && (other == .places || (other == .actions && field == .create))
        }
        return pair(new, old) || pair(old, new)
    }
}

/// Collects the pieces of the menu while a picture of it is taken.
final class MenuPictureInfo {
    struct Piece {
        var frame: CGRect
        var isText: Bool
    }

    static let space = "menuPicture"
    let text: String
    var pieces: [UUID: Piece] = [:]

    init(text: String) { self.text = text }
}

extension EnvironmentValues {
    /// Set while a picture is taken: a text field can't be in one.
    @Entry var menuPicture: MenuPictureInfo?
    @Entry var menuChange: MenuChange?
    /// Pictures of the pieces are moving in their place.
    @Entry var hidesMenuPieces = false
    @Entry var hidesMenuText = false
}

extension View {
    /// A part of the menu that moves on its own.
    func menuPiece() -> some View { modifier(MenuPiece()) }

    /// The text field: comes into focus where it stands.
    func menuText(_ text: String, prompt: String) -> some View { modifier(MenuFieldText(text: text, prompt: prompt)) }
}

/// Not zero: the hidden content is already the real one and takes clicks.
private let hiddenOpacity = 0.011

private struct MenuPiece: ViewModifier {
    @Environment(\.menuPicture) private var picture
    @Environment(\.hidesMenuPieces) private var isHidden

    func body(content: Content) -> some View {
        content
            .opacity(isHidden ? hiddenOpacity : 1)
            // At once: whoever opened the field may have done it in an animation,
            // and the icons were there twice while they faded.
            .animation(nil, value: isHidden)
            .background { if let picture { MenuPieceFrame(picture: picture, isText: false) } }
    }
}

private struct MenuFieldText: ViewModifier {
    let text: String
    let prompt: String

    @Environment(\.menuPicture) private var picture
    @Environment(\.menuChange) private var change
    @Environment(\.hidesMenuText) private var isHidden

    func body(content: Content) -> some View {
        if let picture {
            Text(picture.text.isEmpty ? prompt : picture.text)
                .font(.system(size: 15))
                .foregroundStyle(picture.text.isEmpty ? MagpieTheme.floatingMuted : MagpieTheme.floatingInk)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { MenuPieceFrame(picture: picture, isText: true) }
        } else {
            content
                // Still takes what is typed.
                .opacity(isHidden ? 0 : 1)
                .animation(nil, value: isHidden)
                .onChange(of: text, initial: true) { _, text in change?.typed(text) }
        }
    }
}

private struct MenuPieceFrame: View {
    let picture: MenuPictureInfo
    let isText: Bool
    @State private var id = UUID()

    var body: some View {
        GeometryReader { proxy in
            let _ = picture.pieces[id] = .init(frame: proxy.frame(in: .named(MenuPictureInfo.space)), isText: isText)
            Color.clear
        }
    }
}
