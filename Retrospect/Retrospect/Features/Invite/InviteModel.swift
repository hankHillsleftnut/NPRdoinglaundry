// swiftlint:disable file_length
// The invite gate's one model: merging change 39 (signed out) with 40 + 51 (typing) took it past 600 lines; the
// typing half reads the class's private typing state, so it stays in this file rather than opening those up.
//
//  InviteModel.swift
//  PI1 + PI2: one model for the whole invite moment, so the typed path and the link path end in
//  the same `ready` and the ticket is one instance throughout. It owns the phase and the words,
//  never the network: every door is behind `InviteSource`. Nothing is shown as "yours" before the
//  server said so, and a failed or refused tear keeps the code (the source keeps it).
//
import AuthenticationServices
import Foundation
import Observation

@MainActor @Observable
final class InviteModel {
    /// What the page is doing. One value, so views never cross-fade between "printing" and "ready".
    enum Phase: Equatable {
        /// Signed out, a code waiting (T1).
        case promise
        case signingIn
        /// No code: the ticket takes a typed one (T-alt). Signed in, or signed out (`signedOut`, change 39:
        /// the first thing a new person sees).
        case typed
        /// The check couldn't finish; the code is kept and checked again.
        case waiting(Session.Wait)
        case printing
        case ready
        /// The stub ran to the end; the server hasn't answered yet.
        case sealing
        case torn
        case youreIn
        /// The code can't be used: the ticket shows "already used" / "expired" and no handle.
        case refused(Session.Refusal)
        case suspended
        /// A member opened a link: no page, a toast, the code dropped.
        case alreadyIn
    }

    /// The words under the ticket, other than the phase's own.
    enum Notice: Equatable {
        case signInFailed, wrongCode, rateLimited, typeOffline, typeFailed
        /// f190: signed out, the public door couldn't confirm the code; the signed-in check will decide.
        case unconfirmed
        case sealing, sealOffline, sealFailed, justUsed
    }

    enum Waitlist: Equatable {
        case closed, sheet, joining, failed, joined
    }

    private(set) var phase: Phase
    private(set) var notice: Notice?
    private(set) var face: Session.TicketFace?
    private(set) var firstName: String?
    private(set) var youreIn: Session.YoureIn?
    /// The tiles, while typing (C41.4). Never logged.
    private(set) var tiles = ""
    /// True while a wrong code's tiles are clearing: the field ignores edits.
    private var clearing = false
    /// The row's length while a wrong code clears, so it doesn't re-flow half way through.
    private var clearingSlots: Int?
    /// Review finding 4: whether a pause after 8 characters is checked (tests of the 8-character path turn it on).
    var shortCodesMinted = InviteModel.shortCodesMintedDefault
    /// How long the field is locked for after too many tries, as the server said (review finding 3).
    private(set) var lockSeconds = 60
    /// f190: one per typed code the signed-out preview couldn't confirm (said aloud).
    private(set) var unconfirmedCodes = 0
    /// One per 8 the server quietly refused: said aloud, never shaken (see `InviteModel+Typing`).
    private(set) var quietRefusals = 0
    /// VoiceOver or Switch Control is on: keys come seconds apart, so 8 characters rest longer before the check.
    var slowKeys = false
    /// The code on a printed stub (a link's), for the tiles. Never logged.
    private(set) var printedCode = ""
    private(set) var codeLocked = false
    private(set) var waitlist: Waitlist = .closed
    /// Whether the ticket prints with the rise (a link) or is simply there (typed, relaunch).
    private(set) var printAnimates = false
    /// "begin" shows once the words have landed.
    private(set) var beginVisible = false
    /// The tear has passed its first hole: "keep going."
    var keepGoing = false

    // Counters the views turn into haptics and the shake (each fires once per change).
    private(set) var wrongCodes = 0
    private(set) var rips = 0
    private(set) var reveals = 0
    private(set) var warnings = 0
    private(set) var confirms = 0

    /// The signed-out preview: who kept a place, when the link's preview was live. Gone once signed in:
    /// a face is shown only while it is the one the pending code was fetched for.
    private(set) var preview: Session.TicketFace?
    /// The phone's connection: offline, sign-in and the waitlist rest disabled with the reason.
    private(set) var isOnline = true
    /// Nobody is signed in on this page yet (change 39). On the typed ticket this is the invite-first screen: a
    /// typed code is asked of the public door and a live one becomes the promise; "already a member? sign in"
    /// shows; the waitlist asks for sign-in first. False from the moment a sign-in succeeds.
    private(set) var signedOut: Bool
    /// Where the page hands on to ("begin", or a member who is already in).
    var onFinish: () -> Void = {}
    /// Signed out, the person took one of the gate's doors to the sign-in page (F178, the waitlist).
    var onSignIn: (FirstRunRoute.Door) -> Void = { _ in }

    @ObservationIgnored private let source: any InviteSource
    @ObservationIgnored private let signIn: any SignInCoordinating
    @ObservationIgnored private let sleep: @Sendable (Duration) async -> Void
    @ObservationIgnored private var tearTask: Task<Session.TearOutcome, Never>?
    @ObservationIgnored private var lockTask: Task<Void, Never>?
    /// The typed checks, one at a time and in order: each waits for the one before it.
    @ObservationIgnored private var typedChecks: Task<Void, Never>?
    /// The check that is queued or running, and the tiles it is for.
    @ObservationIgnored private var typedPending: (code: String, task: Task<Void, Never>)?
    @ObservationIgnored private var typedTickets = 0
    /// The rest after an 8th character, before its check.
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// The tiles arrived whole in one edit (a paste), not key by key.
    @ObservationIgnored private var pastedWhole = false
    /// The last 8 the server refused: never sent a second time.
    @ObservationIgnored private var refusedShort: String?

    init(
        phase: Phase,
        source: any InviteSource,
        signIn: any SignInCoordinating,
        preview: Session.TicketFace? = nil,
        face: Session.TicketFace? = nil,
        firstName: String? = nil,
        youreIn: Session.YoureIn? = nil,
        signedOut: Bool = false,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.signedOut = signedOut
        self.phase = phase
        self.source = source
        self.signIn = signIn
        self.preview = preview
        self.face = face
        self.firstName = firstName
        self.youreIn = youreIn
        self.sleep = sleep
        beginVisible = phase == .youreIn
    }

    /// Where a relaunch lands: nothing is spent until the stub separates, so any phase before the
    /// tear comes back whole at `ready`; a torn ticket is already yours.
    static func relaunched(_ phase: Phase) -> Phase {
        switch phase {
        case .printing, .ready, .sealing: .ready
        case .torn, .youreIn: .youreIn
        default: phase
        }
    }

    // MARK: Sign in

    func prepareApple(_ request: ASAuthorizationAppleIDRequest) {
        signIn.prepare(request)
    }

    func appleFinished(_ result: Result<ASAuthorization, any Error>) async {
        guard phase == .promise || phase == .signingIn else { return }
        phase = .signingIn
        notice = nil
        switch await signIn.complete(result) {
        case .cancelled:
            phase = .promise
        case .failed:
            phase = .promise
            notice = .signInFailed
            warnings += 1
        case let .signedIn(name, access):
            signedOut = false
            firstName = name
            preview = nil
            if access == .suspended {
                phase = .suspended
                return
            }
            await receive(source.ticketAfterSignIn(), access: access, typed: false)
        }
    }

    /// The connection came back, or the person tapped retry: a waiting check runs again.
    func retry() async {
        guard case .waiting = phase else { return }
        await receive(source.ticketAfterSignIn(), access: .waitlisted, typed: false)
    }

    /// The page is mounted for someone who is already signed in (a relaunch, or a person let through the door
    /// without a code): the pending code, if any, is checked now, exactly as after a sign-in. Only a page that
    /// opened at the typed ticket does this; one that came through the promise has checked already.
    func startSignedIn(access: Session.AccessState) async {
        guard phase == .typed, access != .suspended else { return }
        await receive(source.ticketAfterSignIn(), access: access, typed: false)
    }

    // MARK: Connection

    /// Follows the phone's connection. When it returns, a waiting check runs again, and a typed code
    /// that couldn't be checked offline is sent again (the characters stay in the field).
    func watch(_ changes: AsyncStream<Bool>) async {
        for await online in changes {
            await connection(online)
        }
    }

    func connection(_ online: Bool) async {
        isOnline = online
        guard online else { return }
        if case .waiting = phase {
            await retry()
        } else if phase == .typed, notice == .typeOffline || notice == .typeFailed, TicketCode.isWhole(tiles) {
            await submitTyped()
        }
    }

    /// The root shows a new preview (a link opened signed out); a signed-in page never shows one.
    func setPreview(_ face: Session.TicketFace?) {
        switch phase {
        case .promise, .signingIn: preview = face
        default: break
        }
    }

    /// A code is waiting (a link opened while the signed-out ticket was up): the page is the promise, as a
    /// link's always was. Only from the signed-out ticket: signed in, a waiting code is checked instead.
    func linkArrived(_ face: Session.TicketFace?) {
        guard signedOut, phase == .typed else { return }
        promise(face)
    }

    /// The signed-out ticket becomes the promise: who kept the place (when known), and Sign in with Apple.
    private func promise(_ face: Session.TicketFace?) {
        preview = face
        notice = nil
        phase = .promise
    }

    /// f190: signed out, a code the preview couldn't confirm can still be checked: sign in, keeping it.
    var offersCheckBySignIn: Bool {
        signedOut && phase == .typed && notice == .unconfirmed
    }

    /// "sign in to check it": the typed code is kept as pending, then sign-in; the signed-in check decides.
    func checkBySignIn() async {
        guard offersCheckBySignIn else { return }
        await source.keepForSignIn(code: tiles)
        onSignIn(.member)
    }

    /// "already a member? sign in" (F178): the signed-out ticket hands to the sign-in page.
    func memberSignIn() {
        guard offersMemberSignIn else { return }
        onSignIn(.member)
    }

    // MARK: The ticket is known

    func receive(_ ticket: Session.Ticket, access: Session.AccessState, typed: Bool) async {
        if await receivedSignedOut(ticket) {
            return
        }
        switch ticket {
        case let .printing(face):
            self.face = face
            notice = nil
            if !typed {
                printedCode = await source.pendingCode() ?? ""
            }
            printAnimates = !typed
            phase = typed ? .ready : .printing
            if typed {
                confirms += 1
            }
        case let .refused(face, reason):
            if typed, reason == .invalid {
                await wrongCode()
            } else {
                self.face = face
                if !typed {
                    printedCode = await source.pendingCode() ?? ""
                }
                printAnimates = !typed
                phase = .refused(reason)
            }
        case let .waiting(wait):
            await waiting(wait, typed: typed)
        case let .youreIn(stub):
            youreIn = stub
            phase = .youreIn
            beginVisible = true
        case .none, .promised: // `.promised` never gets here (`receivedSignedOut`)
            phase = Self.phase(forNoTicket: access, typed: typed)
            beginVisible = phase == .youreIn
        }
    }

    /// The answers that belong to the signed-out ticket (change 39); true when the answer was dealt with here.
    /// Signed out, only the public door answers, and it knows three things: live (the promise, and sign-in),
    /// not a code, try later; the last two take the typed path's own words. Anything else is never shown as
    /// known: nothing is printed, refused by name or let in. Signed in, the check answers, and never "promised".
    private func receivedSignedOut(_ ticket: Session.Ticket) async -> Bool {
        switch ticket {
        case let .promised(face) where signedOut:
            promise(face)
            confirms += 1
            return true
        case .refused(nil, .invalid) where signedOut:
            // f190: the public door's "not live" is never "wrong" here: past the day's cap it answers that even
            // for a right code. The tiles stay (no shake, no clear) and sign-in can check it for real.
            notice = .unconfirmed
            unconfirmedCodes += 1
            return true
        case .waiting where signedOut:
            return false
        case .promised:
            await waiting(.failed, typed: true)
            return true
        default:
            guard signedOut else { return false }
            await waiting(.failed, typed: true)
            return true
        }
    }

    private static func phase(forNoTicket access: Session.AccessState, typed: Bool) -> Phase {
        switch access {
        case .approved: typed ? .alreadyIn : .youreIn
        case .member, .staff: .alreadyIn
        case .suspended: .suspended
        case .waitlisted, .unknown: .typed
        }
    }

    private func waiting(_ wait: Session.Wait, typed: Bool) async {
        guard typed else {
            phase = .waiting(wait)
            return
        }
        switch wait {
        case .offline: notice = .typeOffline
        case let .rateLimited(seconds):
            notice = .rateLimited
            lockSeconds = seconds ?? 60
            lock(for: .seconds(seconds ?? 60))
        case .failed: notice = .typeFailed
        }
        warnings += 1
    }

    private func wrongCode() async {
        notice = .wrongCode
        wrongCodes += 1
        // the tiles clear right to left, 30ms apart; the field is locked meanwhile so typing is not eaten
        clearing = true
        clearingSlots = TicketCode.slots(for: tiles.count)
        defer {
            clearing = false
            clearingSlots = nil
        }
        while !tiles.isEmpty {
            await sleep(.milliseconds(30))
            _ = tiles.popLast()
        }
    }

    private func lock(for duration: Duration) {
        codeLocked = true
        lockTask?.cancel()
        lockTask = Task { [weak self, sleep] in
            await sleep(duration)
            guard !Task.isCancelled else { return }
            self?.codeLocked = false
            if self?.notice == .rateLimited {
                self?.notice = nil
            }
        }
    }

    // MARK: The print

    /// A ticket that comes out of the printer: a usable one, or a refused one.
    var isPrinting: Bool {
        switch phase {
        case .printing, .refused: true
        default: false
        }
    }

    func printFinished() {
        guard phase == .printing else { return }
        phase = .ready
    }

    /// The print isn't replayed: back from the background (or Reduce Motion) it is simply done.
    func skipPrint() {
        printAnimates = false
        printFinished()
    }

    // MARK: The tear

    func tearTouchedDown() {
        guard phase == .ready else { return }
        source.beginTear()
    }

    /// The finger let go before the threshold, or the gesture was cancelled: whole again.
    func tearAbandoned() {
        keepGoing = false
    }

    /// The stub ran to the end (or "tear ticket" was chosen): the code is spent once.
    func commitTear() async {
        guard phase == .ready else { return }
        phase = .sealing
        notice = nil
        let task = Task { await source.tear() }
        tearTask = task
        let slow = Task { [weak self, sleep] in
            await sleep(.milliseconds(400))
            guard !Task.isCancelled, self?.phase == .sealing else { return }
            self?.notice = .sealing
        }
        let outcome = await Self.race(task, limit: .seconds(8), sleep: sleep)
        slow.cancel()
        guard let outcome else {
            // too slow: the stub springs back, the redeem may still land
            springBack(.sealFailed)
            Task { [weak self] in await self?.late(task) }
            return
        }
        await apply(outcome)
    }

    private func late(_ task: Task<Session.TearOutcome, Never>) async {
        let outcome = await task.value
        if case .yours = outcome, phase == .ready || phase == .typed {
            await apply(outcome)
        }
    }

    private func apply(_ outcome: Session.TearOutcome) async {
        switch outcome {
        case let .yours(stub):
            youreIn = stub
            keepGoing = false
            notice = nil
            phase = .torn
            rips += 1
            await sleep(.milliseconds(900))
            phase = .youreIn
            reveals += 1
            await sleep(.milliseconds(400))
            beginVisible = true
        case .used:
            keepGoing = false
            phase = .refused(.used)
            notice = .justUsed
            warnings += 1
        case let .refused(reason):
            keepGoing = false
            phase = .refused(reason)
            warnings += 1
        case .offline:
            springBack(.sealOffline)
        case .rateLimited, .failed, .nothingToRedeem:
            springBack(.sealFailed)
        }
    }

    private func springBack(_ because: Notice) {
        keepGoing = false
        phase = .ready
        notice = because
        warnings += 1
    }

    /// The first of the work and a timer: `nil` when the timer wins. The work keeps running.
    private static func race(
        _ task: Task<Session.TearOutcome, Never>, limit: Duration, sleep: @escaping @Sendable (Duration) async -> Void
    ) async -> Session.TearOutcome? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Session.TearOutcome?, Never>) in
            let done = Platform.Box(false)
            let finish: @Sendable (Session.TearOutcome?) -> Void = { value in
                if done.exchange(true) == false {
                    continuation.resume(returning: value)
                }
            }
            Task { await finish(task.value) }
            Task {
                await sleep(limit)
                finish(nil)
            }
        }
    }

    // MARK: After

    func begin() {
        guard phase == .youreIn, beginVisible else { return }
        source.begin()
        onFinish()
    }

    // MARK: The waitlist

    /// The list is per account (`POST /v2/waitlist`): signed out, the button leads to sign-in first, and the
    /// gate opens the sheet once the person is back, signed in.
    func openWaitlist() {
        guard !signedOut else {
            onSignIn(.waitlist)
            return
        }
        waitlist = .sheet
    }

    func closeWaitlist() {
        if waitlist != .joined {
            waitlist = .closed
        }
    }

    func join(reason: String?) async {
        guard waitlist == .sheet || waitlist == .failed else { return }
        waitlist = .joining
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let joined = await source.joinWaitlist(reason: (trimmed?.isEmpty ?? true) ? nil : trimmed)
        waitlist = joined ? .joined : .failed
        if joined {
            confirms += 1
        } else {
            warnings += 1
        }
    }
}

// MARK: A typed code

/// When a typed code is checked (change 51, F161), kept out of the class body.
extension InviteModel {
    /// Review finding 4: until the server mints 8-character codes (`INVITE_CODE_LENGTH=8`), every real code is
    /// 13, so a pause after 8 characters is never checked (each such check spent a counted guess). Flip this in
    /// the same release that comes before the server switch (see the switch checklist).
    static let shortCodesMintedDefault = false
    /// How long 8 typed characters rest before they are checked: long enough that someone typing an older,
    /// 13-character code straight through never triggers it (the founder's pace is 190 ms a key), short enough
    /// that a new code feels answered at once.
    static let settle: Duration = .milliseconds(600)
    /// The same rest when keys come seconds apart (VoiceOver, Switch Control).
    static let settleSlowKeys: Duration = .seconds(4)

    /// Whatever the field holds now, normalised onto the tiles. When the check runs (change 51, F161):
    /// - 13 characters: at once, as always.
    /// - 8 characters typed key by key: after a rest with no ninth character, and quietly: a "no" keeps the
    ///   tiles and never shakes, because these 8 may be the start of an older code.
    /// - 8 or 13 arriving in one edit (a paste): at once.
    /// - any other count: never.
    func setCode(_ raw: String) {
        guard phase == .typed, !codeLocked, !clearing else { return }
        let next = TicketCode.tiles(from: raw)
        guard next != tiles else { return }
        pastedWhole = next.count - tiles.count > 1 && TicketCode.isWhole(next)
        tiles = next
        if notice == .wrongCode || notice == .typeFailed || notice == .typeOffline || notice == .unconfirmed {
            notice = nil
        }
        settling?.cancel()
        settling = nil
        if next.count == TicketCode.longLength || pastedWhole {
            enqueueCheck(next, quiet: false)
        } else if next.count == TicketCode.shortLength && shortCodesMinted {
            restThenCheck(next)
        }
    }

    /// The tiles as they are now are checked: joins the check already queued or running for them, else starts
    /// one. `insisted` (the keyboard's return key) makes an 8 answer like any whole code: a "no" shakes and clears.
    func submitTyped(insisted: Bool = false) async {
        guard phase == .typed, TicketCode.isWhole(tiles) else { return }
        if let pending = typedPending, pending.code == tiles {
            await pending.task.value
            return
        }
        settling?.cancel()
        settling = nil
        await enqueueCheck(tiles, quiet: !insisted && isQuiet(tiles)).value
    }

    /// 8 characters typed key by key are answered quietly; a pasted 8 and every 13 are not.
    private func isQuiet(_ code: String) -> Bool {
        code.count == TicketCode.shortLength && !pastedWhole
    }

    private func restThenCheck(_ code: String) {
        let rest = slowKeys ? Self.settleSlowKeys : Self.settle
        settling = Task { [weak self, sleep] in
            await sleep(rest)
            guard !Task.isCancelled, let self, phase == .typed, tiles == code else { return }
            settling = nil
            enqueueCheck(code, quiet: true)
        }
    }

    /// One check at a time, in order: `LiveInviteSource` reads its answer from shared state, so two checks
    /// must never overlap. An answer only counts while the tiles still hold the code it was for.
    @discardableResult
    private func enqueueCheck(_ code: String, quiet: Bool) -> Task<Void, Never> {
        let before = typedChecks
        typedTickets += 1
        let ticket = typedTickets
        let task = Task { [weak self] in
            await before?.value
            await self?.runCheck(code, quiet: quiet)
            guard let self, typedTickets == ticket else { return }
            typedPending = nil
            typedChecks = nil
        }
        typedChecks = task
        typedPending = (code, task)
        return task
    }

    private func runCheck(_ code: String, quiet: Bool) async {
        // the person typed on while this waited its turn: nothing is sent
        guard phase == .typed, tiles == code, !clearing else { return }
        if quiet, refusedShort == code {
            refuseQuietly(code)
            return
        }
        let ticket = await source.type(code: code)
        // the person typed on while the server thought: the answer is for something they no longer have
        guard phase == .typed, tiles == code else { return }
        if quiet, case .refused(_, .invalid) = ticket {
            refuseQuietly(code)
            return
        }
        await receive(ticket, access: .waitlisted, typed: true)
    }

    /// The server said no to 8 typed characters. They may be a wrong code, or the first 8 of an older one, so
    /// the words say it didn't work and nothing else happens: the tiles stay, a ninth character carries on.
    private func refuseQuietly(_ code: String) {
        refusedShort = code
        notice = .wrongCode
        quietRefusals += 1
    }

    /// How many tiles the row shows: 8, or 13 once a ninth character is typed (an older code).
    var tileSlots: Int {
        clearingSlots ?? TicketCode.slots(for: shownTiles.count)
    }
}

// MARK: Sample scenarios

#if DEBUG
extension InviteModel {
    /// What a scenario shows beyond its phase: the words, the tiles, the waitlist (`InviteSetup` is
    /// sample data, debug-only; so is this seam: the sample flow and the tests).
    func applySample(_ setup: InviteSetup) {
        notice = setup.notice
        tiles = setup.tiles
        codeLocked = setup.locked
        waitlist = setup.waitlist
        keepGoing = setup.keepGoing
        printAnimates = setup.printAnimates
        printedCode = setup.hasCode ? (setup.shortCode ? SampleInvite.shortCode : SampleInvite.code) : ""
        signedOut = setup.signedOut
        beginVisible = setup.phase == .youreIn
    }
}
#endif
