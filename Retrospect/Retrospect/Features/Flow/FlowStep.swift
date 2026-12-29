//
//  FlowStep.swift
//  FLOW.host (PR 0 of the screens loop): the sample flow's steps and the one table that says where each
//  hand-off goes (pipeline/screens/SCREEN-MAP.md §3.1). Only merged screens are steps; a step with no row
//  for an event stays where it is, so the flow simply ends at the last merged screen. Each later screen PR
//  adds its case here and its rows to `FlowEdge.table`, exactly as `FlowPlan.edges` (FLOW.edges) lists them;
//  the flow tests fail a merged screen whose planned edges are missing. Debug builds only.
//
#if DEBUG
import Foundation

/// The sample flow's steps, in the order of the app.
enum FlowStep: String, CaseIterable, Codable, Sendable {
    /// ON-1/2: the splash and Sign in with Apple (PI0).
    case splash
    /// PI1 + PI2 up to the tear: the typed ticket, the print and the tear.
    case inviteGate
    /// PI2 "you're in", until "begin". The same page as the gate (the ticket is one instance).
    case youreIn
    /// ON-5: privacy (#196), the agreement before the first question (App Review 5.1.2(i), 29 Dec). Moves on with "i agree".
    case privacy
    /// ON-3–9: the questions (#190), the first half (change 44).
    case questions
    /// ON-6: connect (CN.connect, #199), after the first half.
    case connect
    /// ON-3–9: the rest of the questions, after connect (change 44, F150).
    case questionsRest
    /// ON-10: getting ready (GR.ready), after the last question.
    case gettingReady
    /// ON-11: the tease, the player sheet risen over getting ready (PS.sheet), playing on its own.
    case tease
    /// ON-12: the paywall (#255); the sheet has collapsed into its mini-player (PW-Q2 A).
    case paywall
    /// ON-13: first home (#256), the journal tab inside the tab shell with all four tabs (FH-Q1). The end
    /// of the first run: no forward row, no back.
    case firstHome
}

/// A screen's hand-off to the host. Moves inside a screen (a failed sign-in, a wrong code, back between
/// questions) stay in that screen's model and never reach the host.
enum FlowEvent: String, CaseIterable, Sendable {
    /// PI0: the sample sign-in succeeded.
    case signedIn
    /// PI2: the stub came away; the ticket is spent.
    case ticketTorn
    /// PI2: "begin".
    case begin
    /// ON-3–9: every question of the page's part answered (the first half, or the rest).
    case questionsDone
    /// ON-5: "i agree" (29 Dec; it was Retro finishing reading, decision 3, then "next", F53).
    case privacyDone
    /// Back on the first question of the rest, back to connect. Back between questions stays inside ON-3–9.
    case back
    /// ON-6: "continue" or "later" (both go on to the rest of the questions, founder decision 5 and change 44).
    case connectDone
    /// ON-6: the back chevron, back to the first half of the questions, open on its last one.
    case connectBack
    /// ON-10: the first episode is made: the tease rises and plays (row 34, decision 11).
    case episodeReady
    /// ON-11: the tease reached its end (the 10 s mark, decision 11) or its collapse was tapped: the sheet
    /// collapses into the paywall's mini-player (rows 38, 39).
    case teaseEnded
    /// ON-12: either dummy price (DECISIONS 26 Oct night: no "not now", nothing charged): first home (row 41).
    case subscribed
}

/// One edge of the flow: `from` hears `event` and moves to `to`.
struct FlowEdge: Equatable, Sendable {
    let from: FlowStep
    let event: FlowEvent
    let to: FlowStep

    init(_ from: FlowStep, _ event: FlowEvent, _ to: FlowStep) {
        self.from = from
        self.event = event
        self.to = to
    }

    /// Every edge between merged screens, with its SCREEN-MAP §3.1 row (`FlowPlan.edges` is the whole
    /// first run). Splash to first home is whole; first home has no forward row (the first run's end).
    static let table: [Self] = [
        Self(.splash, .signedIn, .inviteGate), // 7
        Self(.inviteGate, .ticketTorn, .youreIn), // 12
        Self(.youreIn, .begin, .privacy), // 13; 29 Dec: the agreement first
        Self(.privacy, .privacyDone, .questions), // 20
        Self(.questions, .questionsDone, .connect), // 19
        Self(.connect, .connectDone, .questionsRest), // 29 (continue) and 30 (later); change 44
        Self(.connect, .connectBack, .questions), // 32; 29 Dec: back to the first half
        Self(.questionsRest, .questionsDone, .gettingReady), // change 44
        Self(.questionsRest, .back, .connect), // change 44
        Self(.gettingReady, .episodeReady, .tease), // 34
        Self(.tease, .teaseEnded, .paywall), // 38 (and 39: the collapse, provisional default)
        Self(.paywall, .subscribed, .firstHome), // 41
    ]
}

extension FlowStep {
    /// Where `event` moves the flow from `step`; nil when the table has no such edge (the step stays).
    static func next(from step: Self, event: FlowEvent, table: [FlowEdge] = FlowEdge.table) -> Self? {
        table.first { $0.from == step && $0.event == event }?.to
    }
}
#endif
