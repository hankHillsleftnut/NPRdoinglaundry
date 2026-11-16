//
//  ShellEnvironment.swift
//  What the shell and its pages say to each other (moved out of ShellPage.swift, which they had outgrown): the
//  shell's word to a page (whether it is shown, the room the mini-player and the bar take, whether a swipe between
//  pages is under way) and a page's word to the shell (show this tab, first home is up, the journal's box is this
//  tall). Outside the shell every value is the quiet one, so a page alone behaves as it always did.
//
import SwiftUI

/// What the shell tells a tab's page: whether it is the one on screen, and how many times its tab was
/// tapped again (scroll to the top when it changes). A page gets it in its builder and, for any view
/// inside it, in the environment (`\.shellTab`). A kept page that isn't shown is still mounted
/// (opacity 0): a page that plays, polls or animates pauses on `isShown == false`.
struct ShellTabContext: Equatable {
    var isShown: Bool
    var reselects: Int
}

extension EnvironmentValues {
    /// The shell's word to the page this view is in. Outside the shell: shown, never re-tapped.
    @Entry var shellTab = ShellTabContext(isShown: true, reselects: 0)
    /// The room the mini-player takes above the bar right now; 0 outside the shell or while it isn't showing.
    @Entry var shellMiniPlayerRoom: CGFloat = 0
    /// B.drawer-b3: how far the screen runs on below a page, under the tab bar (the bar and the home
    /// indicator), so a page drawn to the screen's foot (the journal's turning pages) reaches it. 0 outside
    /// the shell and while the keyboard is up (the bar steps aside).
    @Entry var shellBarRoom: CGFloat = 0
    /// The screen's height, so a page that draws to the screen's edges can measure the room under it; 0 outside the shell.
    @Entry var shellScreenHeight: CGFloat = 0
    /// A page's word to the shell: show this tab (first home's learned card opens You). Outside the shell: nothing.
    @Entry var shellSelectTab: (RTab) -> Void = { _ in }
    /// The journal says whether first home is up: its own episode row is then the one mini-player (F58), so the
    /// shell's floating one stays down while the journal tab is showing. Outside the shell: nothing.
    @Entry var shellFirstHome: (Bool) -> Void = { _ in }
    /// F299: the shell's mini-player is the journal's now-playing surface (something is loaded, and first home isn't
    /// holding it back), so first home's "your first episode is ready" card steps out. False outside the shell.
    @Entry var shellJournalMiniPlayer = false
    /// F308: the journal says how much room its box takes above the bar; the mini-player rests above it. Outside the shell: nothing.
    @Entry var shellJournalLift: (CGFloat) -> Void = { _ in }
    /// F300, F306: a swipe between pages is under way (until the pages land): the journal lies flat like the
    /// other pages, with no desk and no drawer corners. False outside the shell.
    @Entry var shellPaging = false
}

extension View {
    /// Keeps this view clear of the shell's mini-player from inside a NavigationStack. The shell pads its
    /// pages' safe area, but a NavigationStack's content doesn't inherit safe area added in SwiftUI: apply
    /// this inside the stack, on the root and on each destination. Outside a stack it would pad twice.
    func shellMiniPlayerRoom() -> some View {
        modifier(ShellMiniPlayerRoom())
    }
}

private struct ShellMiniPlayerRoom: ViewModifier {
    @Environment(\.shellMiniPlayerRoom) private var room

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, room)
    }
}

/// The pages' place in the strip (F315). The offset is the animated value, and whether a page draws follows it:
/// a page sliding out after a tab tap stays drawn until it has left the screen, and one sliding in is drawn from
/// the moment its edge enters, exactly as under a finger.
struct ShellPagePlace: ViewModifier, Animatable {
    var offset: CGFloat
    var width: CGFloat

    var animatableData: CGFloat {
        get { offset }
        set { offset = newValue }
    }

    /// Only what is on screen draws.
    static func draws(offset: CGFloat, width: CGFloat) -> Bool {
        abs(offset) < max(width, 1)
    }

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .opacity(Self.draws(offset: offset, width: width) ? 1 : 0)
    }
}

/// The shell's words to its pages and theirs back, set in one place.
struct ShellPageWords: ViewModifier {
    let miniPlayerRoom: CGFloat
    let barRoom: CGFloat
    let journalMiniPlayer: Bool
    let paging: Bool
    let drawerFoot: (ShellDrawerFoot?) -> Void
    let firstHome: (Bool) -> Void
    let journalLift: (CGFloat) -> Void

    func body(content: Content) -> some View {
        content
            .environment(\.shellMiniPlayerRoom, miniPlayerRoom)
            .environment(\.shellBarRoom, barRoom)
            .environment(\.shellJournalMiniPlayer, journalMiniPlayer)
            .environment(\.shellPaging, paging)
            .environment(\.shellDrawerFoot, drawerFoot)
            .environment(\.shellFirstHome, firstHome)
            .environment(\.shellJournalLift, journalLift)
    }
}

/// The shell's request for one presentation of an AppSheet. Keyed by the presentation, so a sheet asked
/// for while the last one slides away is a new request (the host opens it once the last has closed), and
/// the closing one keeps its own page and can only dismiss itself.
struct ShellSheetRequest: View {
    let model: ShellModel
    let presentation: Int

    var body: some View {
        let sheet = model.presented
        Color.clear
            .rSheet(
                isPresented: shown, detent: sheet.map { AppRoutes.detent(for: $0) } ?? .full,
                arrival: sheet.map { AppRoutes.arrival(for: $0) } ?? .rise
            ) {
                if let sheet {
                    AppRoutes.sheet(for: sheet, in: AppRouteContext(back: { model.dismissSheet(presentation) }))
                }
            }
    }

    private var shown: Binding<Bool> {
        Binding(get: { model.sheet != nil && model.presentation == presentation }, set: { isShown in
            if !isShown {
                model.dismissSheet(presentation)
            }
        })
    }
}
