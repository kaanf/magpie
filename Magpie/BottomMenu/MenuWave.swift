//
//  MenuWave.swift
//  Magpie
//
//  The bottom menu opening into a field: an edge of glass runs out from the
//  pressed icon to both sides, pushes the icons away, and the field comes into
//  focus behind it. Closing brings the icons back from the same point.
//
//  Here is the shape of the movement (`MenuWave`: where a piece is at one
//  moment), what is on its way (`MenuChange`) and what the menu's content tells
//  about itself (`menuPiece`, `menuText`). MenuStage plays it.
//

import SwiftUI

/// How the menu is changing, at one moment.
nonisolated struct MenuWave: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// `origin`: points from the menu's centre to the pressed icon.
        /// `from`: the menu's width before.
        case open(origin: CGFloat, from: CGFloat)
        /// `to`: the menu's width after.
        case close(origin: CGFloat, to: CGFloat)
    }

    /// From the origin to beyond the far end of the widest menu.
    private static let reach: CGFloat = 400
    /// Width of the edge's soft side.
    static let softness: CGFloat = 80
    private static let push: CGFloat = 46
    private static let blur: CGFloat = 9

    var kind: Kind
    /// 1 = fully there.
    var progress: CGFloat
    var isLeaving: Bool

    static func radius(at progress: CGFloat) -> CGFloat {
        // The edge starts behind the stretching menu, so it stays inside it.
        reach * pow(max(0, progress), 1.25)
    }

    struct Look {
        var opacity: CGFloat = 1
        var blur: CGFloat = 0
        var offset: CGFloat = 0
        var scale: CGFloat = 1
    }

    /// `x`: the piece's distance from the menu's centre; `width`: the menu's,
    /// once it has stretched.
    func look(at x: CGFloat, width: CGFloat) -> Look {
        // At rest nothing may stay blurred, however far it stands.
        if progress >= 1 { return Look() }
        switch kind {
        case .open(let origin, let from):
            let dx = x - origin
            if isLeaving {
                let q = Self.smooth((Self.radius(at: 1 - progress) - abs(dx) + 10) / 70)
                return pushed(q, dx: dx, grows: true)
            }
            let q = Self.smooth((Self.radius(at: progress) - abs(dx)) / Self.softness)
            // What stands at an end of the field travels with the menu's edge
            // (on the left less: the text is there already).
            let behind = max(0, (width - from) / 2 * (1 - progress))
            return Look(opacity: q, blur: Self.blur * (1 - q), offset: x > 0 ? -behind : behind * 0.4)
        case .close(let origin, let to):
            if isLeaving {
                let q = Self.smooth((1 - progress) * 2.2)
                let behind = max(0, (width - to) / 2 * (1 - progress))
                return Look(opacity: 1 - q, blur: Self.blur * q, offset: x > 0 ? -behind : behind)
            }
            let dx = x - origin
            return pushed(1 - Self.smooth((progress * 340 - abs(dx)) / 110), dx: dx, grows: false)
        }
    }

    /// The text field stands still: it comes into focus while it is uncovered.
    var textLook: Look {
        if progress >= 1 { return Look() }
        switch kind {
        case .open:
            return Look(opacity: Self.smooth(progress * 4), blur: Self.blur * (1 - Self.smooth(progress * 1.15)))
        case .close:
            let q = Self.smooth((1 - progress) * 2.2)
            return Look(opacity: 1 - q, blur: Self.blur * q)
        }
    }

    /// `q`: 0 = in its place, 1 = pushed away by the edge.
    private func pushed(_ q: CGFloat, dx: CGFloat, grows: Bool) -> Look {
        let isPressed = abs(dx) < 4
        return Look(opacity: max(0, 1 - q * 1.3),
                    blur: Self.blur * q,
                    offset: isPressed ? 0 : (dx < 0 ? -1 : 1) * Self.push * q,
                    scale: isPressed && grows ? 1 + 0.5 * q : 1 - 0.1 * q)
    }

    static func smooth(_ value: CGFloat) -> CGFloat {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// What the bottom menu shows.
enum MenuContent {
    case places, search, viewer, actions, dropSpots, create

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
    /// The last change is a wave; the others cross-fade.
    private(set) var isWave = false
    /// What the menu may turn into from here, with nothing typed yet.
    private(set) var upcoming: () -> [State] = { [] }
    /// The stage takes the pictures for the next wave ahead of time.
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
        isWave = !MotionPreference.isReduced && Self.isWave(from: now.content, to: content)
    }

    func typed(_ text: String) {
        guard now?.text != text else { return }
        now?.text = text
        onNewLook()
    }

    private static func isWave(from old: MenuContent, to new: MenuContent) -> Bool {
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
    /// A part of the menu that the wave moves on its own.
    func menuPiece() -> some View { modifier(MenuPiece()) }

    /// The text field: uncovered from the origin outwards.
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
