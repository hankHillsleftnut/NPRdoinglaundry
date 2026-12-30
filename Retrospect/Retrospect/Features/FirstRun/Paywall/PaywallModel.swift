//
//  PaywallModel.swift
//  PW.paywall, ON-12 "the plans are the buttons" (Paper p-J-0 22M4-0): the paywall's decisions, apart
//  from the view so they can be tested. A plan button buys that plan (PW.purchase: Apple's sheet, then the
//  server's word; nothing unlocks without it). There is still no "not now" (founder, 26 Oct night), but
//  nobody is ever trapped: when the plans can't be loaded the page offers to carry on, and the host never
//  shows the page when the server doesn't require a plan. Restore asks Apple only on its tap. The
//  mini-player's play never replays the tease: it nudges the lit yearly plan (scopes/PW.paywall.md §6a).
//  The host hears `onDone` once, with why the page was left. Nothing here logs.
//
import Foundation
import Observation

@MainActor @Observable
final class PaywallModel {
    /// Which plan the person chose.
    enum Choice: Hashable {
        case monthly
        case yearly
    }

    /// Why the page was left. Each one goes on to first home.
    enum Exit: Equatable {
        /// Bought, and the server confirmed it.
        case subscribed(Choice?)
        /// A subscription this Apple ID already had, confirmed by the server.
        case restored
        /// The plans couldn't be loaded, and the person carried on without one.
        case plansUnavailable
    }

    /// The page's one life. `left` is terminal: nothing else fires.
    enum Phase: Equatable {
        /// Asking the store for the plans.
        case loading
        /// The store didn't give them: try again, or carry on.
        case loadFailed(Flows.Failure)
        /// The plans are on screen.
        case ready
        /// Moved on to first home.
        case left(Exit)
    }

    /// What the page is in the middle of. Nothing else can be started meanwhile.
    enum Busy: Equatable {
        /// Apple's sheet is up, or the server is being told.
        case buying(Choice)
        /// Sending a purchase again, or asking whether an approval has come.
        case confirming
        case restoring
    }

    /// What just happened, said in one line by the plans.
    enum Notice: Equatable {
        case purchaseFailed
        case offline
        /// Ask to Buy: someone else has to approve it.
        case pending
        case otherAccount
        /// Apple took the purchase; the server hasn't confirmed it yet.
        case unconfirmed
        case nothingToRestore
        case restoreFailed

        var line: String {
            switch self {
            case .purchaseFailed: "that didn't go through. try again."
            case .offline: "you're offline. try again when you're back."
            case .pending: "waiting for approval. you're in as soon as it's approved."
            case .otherAccount: "this apple id's plan belongs to another retro account. sign in to that one to use it."
            case .unconfirmed: "apple has your purchase, but retro couldn't confirm it yet."
            case .nothingToRestore: "nothing to restore on this apple id."
            case .restoreFailed: "couldn't restore. try again."
            }
        }

        /// The pill beside the line, for the two that can be asked again.
        var action: String? {
            switch self {
            case .pending: "check again"
            case .unconfirmed: "try again"
            case .purchaseFailed, .offline, .otherAccount, .nothingToRestore, .restoreFailed: nil
            }
        }

        /// Something went wrong (danger text, the error haptic); the others are plain news.
        var isError: Bool {
            switch self {
            case .purchaseFailed, .unconfirmed, .restoreFailed: true
            case .offline, .pending, .otherAccount, .nothingToRestore: false
            }
        }
    }

    /// The collapsed tease in the mini-player at the top (Paper 22TR-0: paused).
    struct Tease: Equatable {
        let title: String
        let subline: String
        /// 0…1 of the episode played.
        let progress: Double

        /// Paper's words and line, verbatim (22TY-0, 22TX-0, 22TS-0 at 60%; DECISIONS 26 Oct night keeps them).
        static let paper = Tease(title: "the week you started", subline: "your first episode · 4:24 left", progress: 0.6)
    }

    private(set) var phase: Phase = .loading
    /// The plans, once loaded; kept after leaving, so the buttons stay until the page goes.
    private(set) var offer: Flows.Offer?
    private(set) var busy: Busy?
    private(set) var notice: Notice?
    /// Counts the notices shown, so the same line twice is still announced twice.
    private(set) var notices = 0
    /// Counts the mini-player's play taps; the yearly plan nudges on each change.
    private(set) var nudges = 0
    let tease: Tease

    @ObservationIgnored private let paywall: any Flows.Paywall
    @ObservationIgnored private let onDone: (Exit) -> Void
    /// The plan last tapped: what a purchase confirmed later was for.
    @ObservationIgnored private var lastChoice: Choice?
    /// The store is being asked for the plans: a second ask meanwhile is not made.
    @ObservationIgnored private var fetching = false

    init(paywall: any Flows.Paywall, tease: Tease = .paper, onDone: @escaping (Exit) -> Void) {
        self.paywall = paywall
        self.tease = tease
        self.onDone = onDone
    }

    /// Whether the page has been left.
    var hasLeft: Bool {
        if case .left = phase {
            return true
        }
        return false
    }

    // MARK: - The plans

    /// Loads the plans once. A failure is drawn, with try again and a way on.
    func load() async {
        guard phase == .loading, offer == nil, !fetching else { return }
        fetching = true
        let result = await paywall.offer()
        fetching = false
        guard phase == .loading else { return }
        switch result {
        case let .success(offer):
            self.offer = offer
            phase = .ready
        case let .failure(failure):
            phase = .loadFailed(failure)
        }
    }

    /// "try again" on the plans that didn't load.
    func retry() async {
        guard case .loadFailed = phase, busy == nil else { return }
        phase = .loading
        await load()
    }

    /// The way on when the plans can't be loaded: nobody is held at a page that can't sell anything.
    func carryOn() {
        guard case .loadFailed = phase, busy == nil else { return }
        leave(.plansUnavailable)
    }

    // MARK: - Buying

    /// A plan button. The first tap counts; a second while it is being bought, or after leaving, does nothing.
    func choose(_ choice: Choice) async {
        guard phase == .ready, busy == nil, let offer else { return }
        lastChoice = choice
        busy = .buying(choice)
        show(nil)
        let purchase = await paywall.choose(choice == .yearly ? offer.yearly : offer.monthly)
        busy = nil
        switch purchase {
        case .subscribed: leave(.subscribed(choice))
        // the person closed Apple's sheet: nothing is said
        case .cancelled: break
        case .pending: show(.pending)
        case .otherAccount: show(.otherAccount)
        case .unconfirmed: show(.unconfirmed)
        case let .failed(failure): show(failure.isOffline ? .offline : .purchaseFailed)
        }
    }

    /// The pill beside "waiting for approval" and "couldn't confirm it yet": asks again.
    func confirm() async {
        guard !hasLeft, busy == nil, let asked = notice, asked.action != nil else { return }
        busy = .confirming
        let purchase = await paywall.confirm()
        busy = nil
        switch purchase {
        case .subscribed: leave(.subscribed(lastChoice))
        // still waiting, as before
        case .cancelled, .pending: show(asked)
        case .otherAccount: show(.otherAccount)
        case .unconfirmed: show(.unconfirmed)
        case let .failed(failure): show(failure.isOffline ? .offline : .purchaseFailed)
        }
    }

    // MARK: - Restore

    /// "restore": only ever on this tap (Apple may ask for the Apple ID's password).
    func restore() async {
        guard !hasLeft, busy == nil else { return }
        busy = .restoring
        show(nil)
        let outcome = await paywall.restore()
        busy = nil
        switch outcome {
        case .restored: leave(.restored)
        case .nothing: show(.nothingToRestore)
        case .otherAccount: show(.otherAccount)
        // the person closed Apple's sign-in: nothing is said
        case .cancelled: break
        case .offline: show(.offline)
        case .failed: show(.restoreFailed)
        }
    }

    /// The mini-player's play: no replay (founder, 26 Oct night); the lit yearly plan nudges.
    func nudge() {
        guard phase == .ready else { return }
        nudges += 1
    }

    private func show(_ notice: Notice?) {
        guard !hasLeft else { return }
        self.notice = notice
        if notice != nil {
            notices += 1
        }
    }

    private func leave(_ exit: Exit) {
        guard !hasLeft else { return }
        notice = nil
        phase = .left(exit)
        onDone(exit)
    }
}
