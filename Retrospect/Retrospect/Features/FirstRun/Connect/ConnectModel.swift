//
//  ConnectModel.swift
//  CN.connect, ON-6 (Paper p-J-0 2190-0, "approved · from approvals · ON-6"): the connect page's
//  decisions, apart from the view so they can be tested. Retro asks to get to know you; each source
//  you connect fills the knows-you meter a step (founder decision 5: the meter reflects what is
//  connected). Connecting is required (founder, F263: "You can't move on until you've connected it. It's like a
//  mandatory step."): there is no "later", and "continue" stays disabled until at least one source is connected; it
//  then goes on to the rest of the questions (change 44). A connect that fails or is denied keeps the page, says so
//  calmly, and the row's "connect" is the retry; nothing ever counts as connected that the seam didn't connect.
//  Back returns to the first half of the questions. The host hears `onDone` or `onBack` once, never both. Nothing here logs.
//
import Foundation
import Observation

@MainActor @Observable
final class ConnectModel {
    /// ON-6's place in the flow (change 44): 40%, arriving from the first questions' 26% (29 Dec: privacy moved before
    /// them), so the ink crosses the first checkpoint and fills its circle here; the rest of the questions start there.
    static let progress = FlowProgress(from: QuestionsModel.firstProgress.upperBound, to: QuestionsModel.restProgress.lowerBound)

    /// How the page was left: only by "continue", once a source is connected (F263: no skip, no "later").
    enum Exit: Equatable {
        case continued
    }

    /// Where the page is in its one life. `left` is terminal: a host that shows ON-6 again builds a
    /// fresh model.
    enum Phase: Equatable {
        /// On screen; any source can be connected.
        case ready
        /// One source's connect is on its way: a second connect waits for it (continue, if a source is already
        /// connected, and back still work; a connect that lands after the page was left changes nothing here).
        case connecting(Flows.ConnectSource.ID)
        /// Moved on or backed out: nothing else fires.
        case left
    }

    private(set) var phase: Phase = .ready
    /// The last source that landed connected, for the announcement and the haptic.
    private(set) var lastConnected: Flows.ConnectSource?
    /// Counts each source that lands connected: the page's haptic and announcement follow it.
    private(set) var connections = 0
    /// The calm line after a connect that didn't land (failed, denied, offline); nil once one lands or a new one starts.
    private(set) var failureLine: String?
    /// Counts connects that didn't land, so VoiceOver hears each one once.
    private(set) var failures = 0

    /// F336: the source whose account said yes and which had not landed when its connect returned; `keepLooking` lands it.
    private var settlingID: Flows.ConnectSource.ID?
    @ObservationIgnored private let data: any Flows.Connect
    @ObservationIgnored private let onDone: (Exit) -> Void
    @ObservationIgnored private let onBack: () -> Void

    init(
        data: any Flows.Connect,
        onDone: @escaping (Exit) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.data = data
        self.onDone = onDone
        self.onBack = onBack
    }

    // MARK: Reads

    /// "on this iPhone", in the seam's order.
    var onThisIphone: [Flows.ConnectSource] {
        data.sources.filter { $0.group == .onThisIphone }
    }

    /// "your other apps", in the seam's order.
    var yourOtherApps: [Flows.ConnectSource] {
        data.sources.filter { $0.group == .yourOtherApps }
    }

    var knowsYou: Flows.KnowsYou {
        data.knowsYou
    }

    /// The meter's words for where it stands now.
    var meterWords: String {
        Self.meterLabel(for: data.knowsYou.level)
    }

    /// The meter's one line, as VoiceOver reads it when a source lands: the same words the meter shows.
    var announcement: String? {
        lastConnected.map { "\($0.name) connected. \(meterWords)." }
    }

    /// At least one source is connected, as the seam says (never the page's own guess): F263's one condition.
    var hasConnectedSource: Bool {
        data.sources.contains { $0.state == .connected }
    }

    /// "continue" is always drawn and works only once a source is connected (F263).
    var canContinue: Bool {
        hasConnectedSource && phase != .left
    }

    /// The line under the disabled "continue": the last failure, said calmly, else what unlocks it.
    var continueReason: String {
        failureLine ?? Self.connectOneLine
    }

    /// Whether a source's "+ connect" can be pressed now: only while no other connect is out.
    func canConnect(_ source: Flows.ConnectSource) -> Bool {
        source.state.canConnect && (phase == .ready || phase == .connecting(source.id))
    }

    // MARK: Page events

    /// "+ connect" on a row. One connect at a time, only for a source that isn't connected yet,
    /// never after the page was left.
    func connect(_ id: Flows.ConnectSource.ID) async {
        // a source already on its way is never asked to sign in a second time
        guard phase == .ready,
              let source = data.sources.first(where: { $0.id == id }),
              source.state.canConnect, source.state != .connecting
        else { return }
        phase = .connecting(id)
        failureLine = nil
        settlingID = nil
        let outcome = await data.connect(id)
        // the page may have been left while the connect was out: nothing lands on a page that's gone
        guard phase == .connecting(id) else { return }
        phase = .ready
        // connected only when the seam says so and the row shows it: a failure never passes for success
        if outcome == .connected, data.sources.contains(where: { $0.id == id && $0.state == .connected }) {
            lastConnected = data.sources.first { $0.id == id } ?? source
            connections += 1
        } else {
            failureLine = Self.failureLine(for: data.lastFailure)
            if data.lastFailure == .stillConnecting {
                // not a failure: no warning haptic, and the page keeps looking for it
                settlingID = id
            } else {
                failures += 1
            }
        }
    }

    /// The page arrived: read the sources again, so a source connected before (another visit, a relaunch) counts.
    func appeared() async {
        await data.refresh()
    }

    /// "continue": on to the rest of the questions, only once a source is connected (F263).
    func continueOn() {
        guard canContinue else { return }
        leave(.continued)
    }

    /// The back chevron: the host returns to the first half of the questions.
    func back() {
        guard phase != .left else { return }
        phase = .left
        onBack()
    }

    // MARK: Private

    private func leave(_ exit: Exit) {
        guard phase != .left else { return }
        phase = .left
        onDone(exit)
    }

    // MARK: Words (Paper 2190-0, verbatim; lowercase is the design system's)

    static let title = "i'd love to get to know you."
    /// F263: why connecting is required, in one plain line (App Store 5.1.1: say why the data is needed).
    /// Option 1 of two for the founder (the other: "your episodes are made from what you connect, so i need one to start.").
    static let body = "i need at least one to make your first episode. i read, never post."
    /// The meter's label (21C2-0), the only one Paper draws (QUESTION Q2).
    static let meterLabel = "knows you a little"

    /// The meter's words for a level. Paper draws only "knows you a little", so every level says
    /// that until "better" and "well" are drawn (QUESTION Q2).
    static func meterLabel(for _: Flows.KnowsYou.Level) -> String {
        meterLabel
    }

    static let onThisIphoneLabel = "on this iPhone"
    static let yourOtherAppsLabel = "your other apps"
    static let continueTitle = "continue"
    /// Under the disabled "continue" until a source is connected.
    static let connectOneLine = "connect one to go on."

    /// The calm line after a connect that didn't land. Offline says so; anything else (a failure, a denial, a
    /// sign-in left) is one plain retry line. Never anything from the server.
    static func failureLine(for failure: Flows.ConnectFailure?) -> String {
        switch failure {
        case .offline: "you're offline. connect again when you're back."
        // F336: the account said yes and the source has not started yet; the page keeps looking (`keepLooking`)
        case .stillConnecting: "still connecting. it will show here in a moment."
        case .couldNotConnect, nil: "that didn't connect. try again."
        }
    }

    /// F336: the wait between two quiet looks at the sources while a source is on its way.
    nonisolated static let lookEvery: Duration = .seconds(4)
    /// The most looks one wait gets (about two minutes): after that the page stops asking (review, PR #413).
    nonisolated static let mostLooks = 30

    /// Something is on its way: a source whose account said yes and has not landed, or a row the seam shows connecting.
    /// The page looks again only while this is true.
    var isSettling: Bool {
        phase == .ready && (settlingID != nil || data.sources.contains { $0.state == .connecting })
    }

    /// F336 (founder: "it doesn't always immediately reflect that. I had to go back in the onboarding and then get back
    /// to the integrations page"): while a source is on its way, the sources are read again every few seconds, so one
    /// that lands late shows without leaving the page. It stops as soon as nothing is on its way, after `mostLooks`
    /// looks at the most, and when its task is cancelled: the page runs it only while it is on screen and the app is
    /// in front. `wait` is the pause between looks (tests pass their own).
    func keepLooking(wait: @Sendable () async -> Void = { try? await ContinuousClock().sleep(for: ConnectModel.lookEvery) }) async {
        var looks = 0
        while !Task.isCancelled, isSettling, looks < Self.mostLooks {
            await wait()
            guard !Task.isCancelled, isSettling else { break }
            await data.refresh()
            looks += 1
            // a late landing: the row says connected, so the calm line goes and the page says so (haptic, VoiceOver)
            if let id = settlingID, let row = data.sources.first(where: { $0.id == id }), row.state == .connected {
                settlingID = nil
                failureLine = nil
                lastConnected = row
                connections += 1
            }
        }
        if looks >= Self.mostLooks {
            // gave up looking: the next visit, or the app coming forward, reads once more
            settlingID = nil
        }
    }

    /// The app came back to the front (the sign-in sheet closing, the app reopened): read the sources at once.
    func cameForward() async {
        guard phase == .ready else { return }
        await data.refresh()
    }

    /// The row's look for a source's state: connected, on its way (F336: the quiet dot, no pill to press twice), or the pill.
    static func rowState(for state: Flows.ConnectSource.State) -> RSourceRow.State {
        switch state {
        case .connected: .connected
        case .connecting: .syncing
        case .available, .problem, .unknown: .notConnected
        }
    }

    /// The failure line is drawn above "continue" when "continue" already works (a source is connected, so the
    /// disabled button's reason line is not there to carry it). F336: a connect that failed said nothing at all.
    var lineAboveContinue: String? {
        canContinue ? failureLine : nil
    }

    /// Read when the page arrives: where you are, then the title.
    static let arrival = "connect. \(title)"
}
