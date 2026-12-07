//
//  ShellFootInput.swift
//  O2 B (7 Dec, "one pill at the foot"): the one field (`RRetroField`) pinned to the foot of every page, 16 above
//  the tab bar on the 24 margins, where the journal's box and the sessions bar already rest. It is the shell's, as
//  the mini-player is: a swipe between pages moves the pages and never the pill; only its words change (out 140 ms,
//  in 140 ms after 50). Each page says what the pill is on it (`ShellFootInput.Entry`): the journal sends a line,
//  You asks (its field leaves the top of the page), and on the sessions page the pill is a button reading
//  "new journal", 64 shorter, with the lit new-journal button beside it (it scales in from 0.6 on the sheet spring).
//  A page that says nothing (goals) gets "message retro…": the line is handed to the journal, where Retro's answers
//  live, and the shell turns there (a stand-in: O2's notes leave "a home for Retro's answers" on goals open).
//
//  B is the default (graded 8, 7 Dec). Under `-DemoInput today|A` (debug only) the shell hands its pages no foot
//  input and draws nothing. The mini-player rests above the pill on every tab; a tap on the page outside the pill
//  lowers its keyboard.
//  The pill steps out while a page is pushed over the tab (an entry, a goal, settings: those pages have no words for
//  it) and while the keyboard is up for another field. It rides aside with the journal as the drawer opens.
//
import SwiftUI

/// O2 B: what the pill at the foot is on each page. The pages write it; the shell's pill reads it.
@Observable
@MainActor
final class ShellFootInput {
    /// What one page makes of the pill.
    struct Entry {
        /// The page's own words in the empty pill.
        var placeholder: String
        /// What VoiceOver calls the field.
        var label: String
        var text: Binding<String>
        var verb: RRetroField.Verb = .send
        /// Return, or the lit well, with words in the field.
        var submit: (String) -> Void
        /// The pill's field took or lost focus on this page.
        var focus: (Bool) -> Void = { _ in }
        /// The sessions page: the pill is a button (a tap does this), not a field.
        var opens: (() -> Void)?
        /// The sessions page: the lit button beside the pill.
        var lit: (() -> Void)?
    }

    /// The words on a page that has none of its own.
    static let plainWords = "message retro…"
    static let plainLabel = "message retro"

    private(set) var entries: [RTab: Entry] = [:]
    /// The tabs with a page pushed over them: the pill steps out there.
    private(set) var pushed: Set<RTab> = []
    /// A line sent from a page with no thread of its own (goals), on its way to the journal. The journal sends it
    /// and clears this.
    var carried: String?
    /// What is typed on a page with no words of its own, until it is sent.
    var plainDraft = ""
    /// The pill's own field has the keyboard.
    var focused = false
    /// Goes up by one to ask the pill's field to lower its keyboard (a tap on the page outside it).
    private(set) var lowers = 0

    func lowerIfFocused() {
        guard focused else { return }
        lowers += 1
    }

    /// The room the mini-player keeps above the bar on a tab other than the journal: the pill's, while it shows
    /// there with the keyboard down. Nothing under another look.
    static func playerRoom(look: RInputLook, pushed: Bool, keyboardUp: Bool) -> CGFloat {
        look.pinsToFoot && !pushed && !keyboardUp ? ShellFootPill.room : RDimension.space0
    }

    func set(_ entry: Entry, for tab: RTab) {
        entries[tab] = entry
    }

    func report(_ tab: RTab, pushed isPushed: Bool) {
        guard pushed.contains(tab) != isPushed else { return }
        if isPushed {
            pushed.insert(tab)
        } else {
            pushed.remove(tab)
        }
    }

    /// Whether the pill shows: not over a pushed page, and not while the keyboard is up for some other field.
    static func shows(pushed: Bool, keyboardUp: Bool, focused: Bool) -> Bool {
        !pushed && (!keyboardUp || focused)
    }
}

extension EnvironmentValues {
    /// O2 B: the shell's foot input, for a page to say what the pill is on it. Nil outside the shell and whenever
    /// the look isn't B, so a page then draws its own field as it always did.
    @Entry var shellFootInput: ShellFootInput?
    /// The tab a page sits in, so a stack inside it can tell the foot input a page is pushed. Nil outside the shell.
    @Entry var shellFootTab: RTab?
}

/// O2 B: the pill over the pages' end. Its own small view (as the bar and the mini-player are), so a frame of a swipe
/// runs this body and never the shell's.
struct ShellFootPill: View {
    /// The pill rests 16 above the tab bar, where the journal's box and the sessions bar rest.
    static let lift = RDimension.space4
    /// The room the pill takes at the foot of a page: itself and its lift.
    static let room = RRetroField.height + lift
    /// The lit button comes in from 0.6 of its size (O2 standard row 9).
    static let litFrom = 0.6

    let motion: ShellMotion
    let input: ShellFootInput
    let turn: ShellSwipeRule.Turn
    let rides: Bool
    let keyboardUp: Bool
    let centreAbove: CGFloat

    /// The page whose words the pill shows. It follows the page mostly on screen, on its own animation: the strip's
    /// own moves switch animations off, and the words must still cross over.
    @State private var drawn: RTab?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        shellPerfBody("ShellFootPill")
        let turning = motion.turning, drawerFoot = motion.drawerFoot, pull = motion.pull
        var turn = turn
        turn.pull += pull
        let shown = turn.shown
        let tab = drawn ?? shown
        let entry = input.entries[tab] ?? plain
        let shows = ShellFootInput.shows(pushed: input.pushed.contains(tab), keyboardUp: keyboardUp, focused: input.focused)
        return HStack(spacing: RDimension.space2) {
            RRetroField(
                placeholder: entry.placeholder, label: entry.label, text: entry.text, verb: entry.verb,
                opens: entry.opens, onSubmit: entry.submit
            )
            .lowers(on: input.lowers)
            .reportsFocus { now in
                input.focused = now
                entry.focus(now)
            }
            if let lit = entry.lit {
                Button(action: lit) {
                    RSymbol(name: "plus", tint: RColor.glowPrimaryForeground, weight: .semibold)
                        .frame(width: RRetroField.height, height: RRetroField.height)
                        .rLit(RRetroField.radius)
                }
                .rPress(haptic: RHaptic.press)
                .accessibilityLabel("new journal, by voice")
                // Reduce Motion: it only fades
                .transition(reduceMotion
                    ? AnyTransition.opacity.animation(RMotion.standard(RNumber.motionDurationFast))
                    : AnyTransition.scale(scale: Self.litFrom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, RDimension.spaceScreenMargin)
        .padding(.bottom, Self.lift)
        .opacity(shows ? 1 : 0)
        .allowsHitTesting(shows)
        .accessibilityHidden(!shows)
        .animation(RMotion.standard(RNumber.motionDurationFast), value: shows)
        // the pill rides the conversation page aside as the drawer opens, as the mini-player does (F305)
        .modifier(ShellDrawerRide(foot: rides && !turning ? drawerFoot : nil, centreAbove: centreAbove))
        .onChange(of: shown, initial: true) { _, now in
            guard drawn != nil else {
                drawn = now
                return
            }
            // the pill's width (64 shorter beside the lit button) moves on the sheet spring; Reduce Motion: 140 ms
            withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) { drawn = now }
        }
        .accessibilityIdentifier("shell.footInput")
    }

    /// A page with no words of its own: the line goes to the journal, and the shell turns there to show it land.
    private var plain: ShellFootInput.Entry {
        ShellFootInput.Entry(
            placeholder: ShellFootInput.plainWords,
            label: ShellFootInput.plainLabel,
            text: Binding(get: { input.plainDraft }, set: { input.plainDraft = $0 }),
            submit: { words in
                input.plainDraft = ""
                input.carried = words
                motion.selectTab(.journal)
            }
        )
    }
}

// MARK: - The pages' side

/// O2 B: a page keeps the pill's room at its foot, so its last row rests clear of the pill.
private struct ShellFootRoom: ViewModifier {
    @Environment(\.shellFootInput) private var foot

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, foot == nil ? RDimension.space0 : ShellFootPill.room)
    }
}

/// O2 B: a stack tells the foot input when a page is pushed over its tab; the pill steps out until it is popped.
private struct ShellFootReportsPushed: ViewModifier {
    let pushed: Bool
    @Environment(\.shellFootInput) private var foot
    @Environment(\.shellFootTab) private var tab

    func body(content: Content) -> some View {
        content
            .onChange(of: pushed, initial: true) { _, isPushed in
                if let tab {
                    foot?.report(tab, pushed: isPushed)
                }
            }
            .onDisappear {
                if pushed, let tab {
                    foot?.report(tab, pushed: false)
                }
            }
    }
}

extension View {
    /// O2 B: room for the pill at the foot of a scrolling page. Nothing outside the shell or under another look.
    func shellFootRoom() -> some View {
        modifier(ShellFootRoom())
    }

    /// O2 B: tells the shell's foot input whether this stack has a page pushed.
    func shellFootReportsPushed(_ pushed: Bool) -> some View {
        modifier(ShellFootReportsPushed(pushed: pushed))
    }
}
