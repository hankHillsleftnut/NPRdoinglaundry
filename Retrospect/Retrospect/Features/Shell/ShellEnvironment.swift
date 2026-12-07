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
    @Entry var shellSelectTab = ShellWord<RTab>.quiet
    /// The journal says whether first home is up: its own episode row is then the one mini-player (F58), so the
    /// shell's floating one stays down while the journal tab is showing. Outside the shell: nothing.
    @Entry var shellFirstHome = ShellWord<Bool>.quiet
    /// F299: the shell's mini-player is the journal's now-playing surface (something is loaded, and first home isn't
    /// holding it back), so first home's "your first episode is ready" card steps out. False outside the shell.
    @Entry var shellJournalMiniPlayer = false
    /// F308: the journal says how much room its box takes above the bar; the mini-player rests above it. Outside the shell: nothing.
    @Entry var shellJournalLift = ShellWord<CGFloat>.quiet
    /// F300, F306: a swipe between pages is under way (until the pages land): the journal lies flat like the
    /// other pages, with no desk and no drawer corners. False outside the shell.
    @Entry var shellPaging = false
}

/// A page's word back to the shell, in a form the environment can compare (F568). These words were plain closures,
/// and two closures never compare equal: every time anything in the environment above a page changed (a swipe
/// starting or landing, the scroll lock), each view holding one was told its word had changed and ran its body
/// again. The journal page and the drawer's turn both hold one, so the heaviest page in the app was rebuilt two or
/// three times a swipe for nothing (`_printChanges`: "_reportLift changed", "_reportFoot changed"). A word is the
/// same word while it has the same owner, which is what the readers need: the owner's closure is made once.
/// So: one closure per owner. Equality never looks at the closure, and a reader whose body does not run again keeps
/// the one it has; a closure that captures values that change needs an owner of its own for each of them.
struct ShellWord<Value>: Equatable {
    private let owner: ObjectIdentifier?
    private let say: (Value) -> Void

    /// `owner` is the object the closure reports to (the shell's motion, a stack's own state): one word each.
    init(owner: AnyObject, _ say: @escaping (Value) -> Void) {
        self.owner = ObjectIdentifier(owner)
        self.say = say
    }

    private init() {
        owner = nil
        say = { _ in }
    }

    /// Outside the shell: said to nobody.
    static var quiet: ShellWord {
        ShellWord()
    }

    func callAsFunction(_ value: Value) {
        say(value)
    }

    static func == (lhs: ShellWord, rhs: ShellWord) -> Bool {
        lhs.owner == rhs.owner
    }
}

/// Something for a view's own word to belong to, when the word writes the view's state (kept in `@State`).
final class ShellWordOwner {}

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

/// The pages' place in the strip (F315, F568). A page rests one page-width from its neighbour (`place`: a layout
/// offset that changes only when the tab up changes), and the finger's pull is added on top as a transform of the
/// page's one layer that layout never sees (`ShellPull`). So a frame of a swipe moves a layer and nothing inside
/// the page is laid out, measured or told it moved: no GeometryReader, scroll view or `onGeometryChange` in a page
/// runs again 120 times a second, which they did while the pull was part of the layout offset. Whether a page
/// draws follows the two together: a page sliding out stays drawn until it has left the screen, and one sliding in
/// is drawn from the moment its edge enters, exactly as under a finger.
struct ShellPagePlace: ViewModifier, Animatable {
    /// Where the page rests in the strip, from the one up.
    var place: CGFloat
    /// The finger's pull (or what is left of a landing), and a still's held pull.
    var pull: CGFloat
    var width: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(place, pull) }
        set {
            place = newValue.first
            pull = newValue.second
        }
    }

    /// Only what is on screen draws.
    static func draws(offset: CGFloat, width: CGFloat) -> Bool {
        abs(offset) < max(width, 1)
    }

    func body(content: Content) -> some View {
        content
            .modifier(ShellPull(x: pull).ignoredByLayout())
            .offset(x: place)
            .opacity(Self.draws(offset: place + pull, width: width) ? 1 : 0)
    }
}

/// The pull as a transform of the page's layer alone (F568): drawn, never laid out.
struct ShellPull: GeometryEffect {
    var x: CGFloat

    var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    func effectValue(size _: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// What moves in the shell on every frame of a gesture, and the pages' words back to the shell (PERF-AUDIT-1 A1, A2).
/// The finger's pull on the strip of pages and the drawer's turn used to be the shell's own state, so every frame of a
/// swipe ran the whole shell's body again, which built every page again and handed each a fresh set of closures: the
/// journal was rebuilt 120 times a second. Now they live here, and only the few small views that draw them (a page's
/// place in the strip, the bar, the mini-player, the pages' feet) read them. The closures a page calls are made once
/// and never change, so reading one never reruns a page.
@Observable
@MainActor
final class ShellMotion {
    /// B.tab-swipe (change 2): the finger's pull on the strip of pages (0 at rest).
    var pull: CGFloat = 0
    /// A finger has the strip.
    var paging = false
    /// F300, F306: a swipe between pages is under way, until the pages have landed. F568: it lives here, not in the
    /// shell's own state, so the first frame of a swipe and its lift run the few small views that read it and never
    /// the shell's body (which builds every page's wrapper again: 40 ms of a debug frame on the simulator).
    var turning = false
    /// F568: the page a released strip is springing to: it takes the touches from the lift; the tab changes at rest.
    var settlingTo: RTab?
    /// F259: where the journal's pages are during the drawer's turn (nil flat and closed).
    private(set) var drawerFoot: ShellDrawerFoot?
    /// F308: the room the journal's box takes above the bar (the mini-player rests above it on the journal).
    private(set) var journalLift: CGFloat = 0

    /// F568: the landing the strip is springing to, until the tab changes at its rest. Read between frames only.
    @ObservationIgnored private(set) var landing: ShellSwipeRule.Landing?
    @ObservationIgnored private var landingsAsked = 0
    /// F571: how far the finger had gone when its swipe was recognised; the strip follows from there.
    @ObservationIgnored var slop: CGFloat = 0

    /// The shell this belongs to, and its own turn of the strip to a tab (F315): set by the shell as it draws.
    @ObservationIgnored weak var model: ShellModel?
    @ObservationIgnored var turnTo: (RTab) -> Void = { _ in }

    /// The pages' words to the shell, the same closures for the shell's whole life.
    @ObservationIgnored private(set) lazy var reportDrawerFoot: (ShellDrawerFoot?) -> Void = { [weak self] foot in
        guard let self, foot != drawerFoot else { return }
        drawerFoot = foot
    }

    @ObservationIgnored private(set) lazy var reportJournalLift: (CGFloat) -> Void = { [weak self] lift in
        guard let self, lift != journalLift else { return }
        journalLift = lift
    }

    @ObservationIgnored private(set) lazy var reportFirstHome: (Bool) -> Void = { [weak self] showing in
        self?.model?.setFirstHome(showing)
    }

    @ObservationIgnored private(set) lazy var selectTab: (RTab) -> Void = { [weak self] tab in
        self?.turnTo(tab)
    }

    @ObservationIgnored private(set) lazy var present: (AppSheet) -> Void = { [weak self] sheet in
        self?.model?.present(sheet)
    }

    // MARK: - A landing (F568)

    /// The finger lifted toward `to`: the strip springs there, that page takes the touches, and the tab waits.
    func land(from: RTab, to: RTab) -> ShellSwipeRule.Landing {
        landingsAsked += 1
        let landing = ShellSwipeRule.Landing(from: from, to: to, id: landingsAsked)
        self.landing = landing
        settlingTo = to
        return landing
    }

    /// What finishing a landing asks of the shell: the tab to change to, or none when the tab was changed from
    /// outside while the strip was on its way.
    struct Landed: Equatable {
        var select: RTab?
    }

    /// The strip is at its landing page, or the tab is needed now (a new swipe, a tap on the bar). The pull is given
    /// up in the same pass as the tab change the caller makes, so nothing on screen moves. Nil when no landing is
    /// on its way: whoever finishes it first finishes it, once.
    func commitLanding(selection: RTab) -> Landed? {
        guard let landing else { return nil }
        self.landing = nil
        pull = 0
        settlingTo = nil
        return Landed(select: selection == landing.from ? landing.to : nil)
    }

    /// The tab was changed from outside while a landing was on its way: the strip rests where that change put it.
    func dropLanding() {
        guard landing != nil else { return }
        landing = nil
        pull = 0
        settlingTo = nil
    }

    /// A drag the system took away: the strip is let go where it is.
    func cancel() {
        pull = 0
        paging = false
    }
}

/// One page in the strip (F315, A1). It alone reads the finger's pull, so a swipe moves the pages without building
/// them again: the page it holds is the same value on every frame.
struct ShellPageSlot<Page: View>: View {
    let motion: ShellMotion
    let tab: RTab
    /// The page is the tab up (or a still holds the strip): what it is told at rest.
    let isUp: Bool
    let runsPrompts: Bool
    /// The page's place in the strip from the one up, before the pull.
    let place: CGFloat
    /// The still's held pull, in points.
    let held: CGFloat
    let width: CGFloat
    let page: Page

    var body: some View {
        shellPerfBody("ShellPageSlot")
        // the page that takes touches: the one up, or from the lift the one the strip is landing on
        let takes = motion.settlingTo.map { $0 == tab } ?? isUp
        return page
            // A18: a page out of sight stops its self-writing placeholder's clock; both run through a swipe
            .environment(\.rTypingPromptsRun, runsPrompts || motion.turning)
            // C4 (7 Dec): what a tab's stack moves on its own clock (a goal's back move) stays in the tab's own
            // slot and never shows in the next tab's place. Sideways only: above and below the page nothing is
            // cut, so the journal box's shadow at the bar (f281) still falls past the page's foot.
            .clipShape(ShellSideClip())
            .modifier(ShellPagePlace(place: place, pull: motion.pull + held, width: width))
            .allowsHitTesting(takes)
            .accessibilityHidden(!takes)
    }
}

/// C4: a page's own width, and every height: the slot cuts a page at its sides only.
struct ShellSideClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: RDimension.space0, dy: -rect.height))
    }
}

/// The shell's words to its pages and theirs back, set in one place.
struct ShellPageWords: ViewModifier {
    let miniPlayerRoom: CGFloat
    let barRoom: CGFloat
    let journalMiniPlayer: Bool
    /// A still holds the strip mid-swipe; a real swipe is read from the motion here, not passed in (F568).
    let held: Bool
    let motion: ShellMotion

    func body(content: Content) -> some View {
        content
            .environment(\.shellMiniPlayerRoom, miniPlayerRoom)
            .environment(\.shellBarRoom, barRoom)
            .environment(\.shellJournalMiniPlayer, journalMiniPlayer)
            .environment(\.shellPaging, held || motion.turning)
            // a finger on the strip keeps the pages from scrolling under it
            .scrollDisabled(motion.paging)
            .environment(\.shellDrawerFoot, ShellWord(owner: motion, motion.reportDrawerFoot))
            .environment(\.shellFirstHome, ShellWord(owner: motion, motion.reportFirstHome))
            .environment(\.shellJournalLift, ShellWord(owner: motion, motion.reportJournalLift))
            .environment(\.shellSelectTab, ShellWord(owner: motion, motion.selectTab))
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
            .rSheet(isPresented: shown, detent: sheet.map { AppRoutes.detent(for: $0) } ?? .full) {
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
