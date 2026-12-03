import Foundation
import Observation

extension Session {
    /// The invite, from a link or a typed code to the tear (PL1.7, amended by
    /// PL1.7d): the code is checked after sign-in and spent only at the tear.
    /// The code lives in the store's pending slot until the tear succeeds and
    /// is never logged; the face is kept only for the screen.
    @MainActor @Observable
    final class InviteCenter: InvitePending {
        private(set) var access: AccessState = .unknown
        private(set) var ticket: Ticket = .none
        /// The face of a link's code, looked up before sign-in ("priya kept a place for you"). Nil when the code
        /// isn't live, there was no connection, or the person is signed in. Never kept beyond the screen's life.
        private(set) var previewFace: TicketFace?
        /// The pending slot's mirror (`InvitePending`): changed only by `setPending` and `readPending`.
        private(set) var hasPendingCode = false

        private let store: Store
        private let client: any Backend.Sending
        private let session: Manager
        private let log: any Platform.LogSink
        private let makeKey: @Sendable () -> UUID
        private var tearKey: UUID?
        private var tearing: Task<TearOutcome, Never>?
        private var checking: Task<Void, Never>?
        private var watching: Task<Void, Never>?
        private let generation = InviteGeneration()
        private var observedSession: State?
        private var checkAgain = false
        private var checkingGeneration: Int?
        /// The newest typed code or link still in flight (its generation), and the pending checks waiting on it.
        private var liveIntent: Int?
        private var typedAnswers = 0
        private var intentWaiters: [CheckedContinuation<Void, Never>] = []

        private struct Operation {
            let generation: Int
            let session: State
        }

        /// Counts writes to the slot, so a read that started before a write
        /// can't put back the value the write replaced.
        private var slotWrites = 0

        init(store: Store, client: any Backend.Sending, session: Manager, log: any Platform.LogSink, makeKey: @escaping @Sendable () -> UUID = UUID.init) {
            self.store = store
            self.client = client
            self.session = session
            self.log = log
            self.makeKey = makeKey
        }

        /// Follows the session: `access` tracks it, and a sign-out clears the ticket.
        func start() {
            guard watching == nil else { return }
            let session = session
            watching = Task { [weak self] in
                // A code kept by an earlier launch (a link opened, the app killed) counts.
                _ = try? await self?.readPending()
                for await state in session.states() {
                    guard let self else { return }
                    apply(state)
                    // A code from a link opened before sign-in is checked as soon as the
                    // session is signed in, not when some screen happens to ask. Never
                    // while a tear is in flight, and never in the loop itself: a slow
                    // check must not hold up the next state (a sign-out).
                    if case .signedIn = state, tearing == nil {
                        Task { [weak self] in await self?.afterSignIn() }
                    }
                }
            }
        }

        /// The session's current state, read once (tests, and before `start`).
        func sync() async {
            await apply(session.state)
            _ = try? await readPending()
        }

        // MARK: A code arrives

        /// From the router: a code from a link, kept for after sign-in. Not a
        /// code at all → refused without a request; already signed in →
        /// checked now.
        func received(code raw: String) async {
            var kept = false
            await intent { kept = await self.keep(link: raw, operation: $0) }
            // The link's own check runs once its intent is over: a check waits for intents in flight.
            if kept {
                await afterSignIn()
            }
        }

        /// True when the link's code was kept for someone signed in: it is checked next.
        private func keep(link raw: String, operation: Operation) async -> Bool {
            guard let code = InviteCode.normalise(raw) else {
                ticket = .refused(nil, .invalid)
                return false
            }
            guard await noteCode(code, operation: operation), await setPending(code, operation: operation) else { return false }
            log.record(.inviteReceived)
            if case .signedIn = operation.session {
                previewFace = nil
                return true
            }
            let face = await preview(code: code)
            guard await isCurrent(operation) else { return false }
            previewFace = face
            return false
        }

        /// `GET /public/invites/:code`: the ticket's face for a live code; nil for anything else, an error or no
        /// connection (a preview is a courtesy: nothing is shown, nothing is said).
        func preview(code raw: String) async -> TicketFace? {
            guard let code = InviteCode.normalise(raw),
                  let answer = try? await client.send(Backend.Endpoints.InvitePreview(code: code)),
                  answer.live
            else { return nil }
            return answer.face
        }

        /// Typed on the invite screen: checked, and kept as the pending code
        /// only when it can be used. With nobody signed in (change 39: the code comes
        /// first) the public door answers instead, and a live code is promised.
        /// f190: signed out, the public door couldn't confirm a typed code (it may be over the day's cap, or
        /// wrong). The person chose "sign in to check it": the code is kept as the pending code, unchecked, so
        /// the signed-in check (per account, §2.2) decides after sign-in. Nothing is spent or let in here.
        func keepPending(code raw: String) async {
            await intent { operation in
                guard let code = InviteCode.normalise(raw), await self.noteCode(code, operation: operation) else { return }
                _ = await self.setPending(code, operation: operation)
            }
        }

        /// An edit owns the intent immediately, even while its check is queued behind an older one.
        func invalidateTypedCheck() {
            advance()
        }

        func type(code raw: String) async {
            await intent { await self.typed(raw, operation: $0) }
        }

        private func typed(_ raw: String, operation: Operation) async {
            guard let code = InviteCode.normalise(raw) else {
                ticket = .refused(nil, .invalid)
                typedAnswers += 1
                return
            }
            guard case .signedIn = operation.session else {
                await typeSignedOut(code, operation: operation)
                return
            }
            let outcome = await check(code)
            guard await isCurrent(operation) else { return }
            if case .printing = outcome {
                guard await noteCode(code, operation: operation), await setPending(code, operation: operation) else { return }
            }
            guard await isCurrent(operation) else { return }
            ticket = outcome
            typedAnswers += 1
        }

        /// `GET /public/invites/:code` for a typed code, nobody signed in. A live code waits for sign-in; an
        /// unconfirmed one stays on the tiles. Only this operation may keep or publish its answer.
        private func typeSignedOut(_ code: String, operation: Operation) async {
            do {
                let answer = try await client.send(Backend.Endpoints.InvitePreview(code: code))
                guard await isCurrent(operation) else { return }
                guard answer.live else {
                    ticket = .refused(nil, .invalid)
                    return
                }
                guard await noteCode(code, operation: operation), await setPending(code, operation: operation) else { return }
                previewFace = answer.face
                ticket = .promised(answer.face)
            } catch let failure as Backend.Failure {
                guard await isCurrent(operation) else { return }
                ticket = Self.ticket(for: failure).0
            } catch {
                guard await isCurrent(operation) else { return }
                ticket = .waiting(.failed)
            }
        }

        /// After sign-in (and on every active scene while waiting): a pending
        /// code is checked, never redeemed. The server says whether the person
        /// is already in (then the leftover code is dropped) or already redeemed it.
        func afterSignIn() async {
            if let checking {
                // A newer link may finish its slot write while the old check is still returning.
                if checkingGeneration != generation.current {
                    checkAgain = true
                }
                await checking.value
                return
            }
            let task = Task {
                repeat {
                    checkAgain = false
                    await checkPending()
                } while checkAgain && !Task.isCancelled
                checking = nil
                checkingGeneration = nil
            }
            checking = task
            await task.value
        }

        /// On the next active scene or connection: only a waiting ticket checks again.
        func retryIfWaiting() async {
            guard case .waiting = ticket else { return }
            await afterSignIn()
        }

        // MARK: The tear

        /// Touch-down on the stub: one key for this tear, reused by a retry.
        func beginTear() {
            if tearKey == nil {
                tearKey = makeKey()
            }
        }

        /// The stub separates: the code is spent, once. A second call while
        /// one is in flight gets the first call's outcome.
        func tear() async -> TearOutcome {
            if let tearing {
                return await tearing.value
            }
            let task = Task { await redeemPending() }
            tearing = task
            let outcome = await task.value
            tearing = nil
            return outcome
        }

        // MARK: Access and the waitlist

        /// `GET /v2/access`: the state, kept with the session.
        func refreshAccess() async throws -> AccessInfo {
            let info = try await client.send(Backend.Endpoints.Access())
            await session.setAccess(info.state)
            access = info.state
            return info
        }

        func joinWaitlist(reason: String?) async throws -> Bool {
            try await client.send(Backend.Endpoints.JoinWaitlist(reason: reason)).onWaitlist
        }

        func myInvites() async throws -> [Invite] {
            try await client.send(Backend.Endpoints.InvitesMine()).invites
        }

        // MARK: Inside

        private func beginOperation() async -> Operation? {
            let started = advance()
            let state = await session.state
            guard generation.isCurrent(started), !Task.isCancelled else { return nil }
            apply(state)
            return Operation(generation: generation.current, session: state)
        }

        private func beginSignedInOperation() async -> Operation? {
            guard let operation = await beginOperation(), case .signedIn = operation.session else { return nil }
            return operation
        }

        /// The pending check is not a new intent, so it takes no generation of its own (it would end a typed code's
        /// check, PL1.3) and never shares one with an intent in flight: it waits while a typed code or link owns the
        /// current generation, then joins one that did not move while the session was read. A later intent, tear or
        /// departure still ends it. Nil: nobody is signed in, or a typed code answered meanwhile (the ticket is its).
        private func joinSignedInOperation() async -> Operation? {
            let answered = typedAnswers
            while !Task.isCancelled {
                while intentInFlight {
                    await withCheckedContinuation { intentWaiters.append($0) }
                }
                let seen = generation.current
                let state = await session.state
                guard generation.isCurrent(seen), !intentInFlight else { continue }
                apply(state)
                guard case .signedIn = state, answered == typedAnswers else { return nil }
                return Operation(generation: generation.current, session: state)
            }
            return nil
        }

        /// An intent that something newer superseded is over for the check, even while its request is still out.
        private var intentInFlight: Bool {
            liveIntent.map(generation.isCurrent) ?? false
        }

        /// A typed code or a link, from its start to its last write: the pending check stays out of its way.
        private func intent(_ work: (Operation) async -> Void) async {
            var mine = advance()
            liveIntent = mine
            let state = await session.state
            if generation.isCurrent(mine), !Task.isCancelled {
                apply(state)
                mine = generation.current
                liveIntent = mine
                await work(Operation(generation: mine, session: state))
            }
            if liveIntent == mine {
                liveIntent = nil
            }
            wakeChecks()
        }

        /// Every change of generation goes through here: a check waiting on a superseded intent goes on.
        @discardableResult
        private func advance() -> Int {
            let value = generation.advance()
            wakeChecks()
            return value
        }

        private func wakeChecks() {
            let waiters = intentWaiters
            intentWaiters = []
            waiters.forEach { $0.resume() }
        }

        private func isCurrent(_ operation: Operation) async -> Bool {
            guard generation.isCurrent(operation.generation), !Task.isCancelled else { return false }
            let state = await session.state
            guard generation.isCurrent(operation.generation), !Task.isCancelled else { return false }
            guard Self.sameSession(state, operation.session) else {
                apply(state)
                return false
            }
            return true
        }

        /// Access may change during a successful tear; a different person or signed-out state ends the work.
        private static func sameSession(_ left: State, _ right: State) -> Bool {
            switch (left, right) {
            case let (.signedIn(left, _), .signedIn(right, _)): left == right
            default: left == right
            }
        }

        private func apply(_ state: State) {
            if let observedSession, !Self.sameSession(state, observedSession) {
                advance()
                previewFace = nil
            }
            observedSession = state
            switch state {
            case let .signedIn(_, access):
                self.access = access
            case .signedOut:
                access = .unknown
                ticket = .none
                tearKey = nil
            case .locked:
                break
            }
        }

        private func checkPending() async {
            while true {
                guard let operation = await joinSignedInOperation() else { return }
                checkingGeneration = operation.generation
                checkAgain = false
                guard case let .success(pending) = await readPendingOrReport(), await isCurrent(operation) else { return }
                guard let pending else {
                    if case .waiting = ticket {
                        ticket = .none
                    }
                    return
                }
                // Every pending code is checked, whatever the access state: the server decides.
                let outcome = await check(pending)
                guard case let .success(latest) = await readPendingOrReport() else { return }
                // A different code (including a cleared slot) owns the next check. An edit or session change
                // with the same slot still invalidates this result; it cannot publish or clear anything.
                if latest != pending {
                    continue
                }
                await publish(outcome, of: pending, operation: operation)
                return
            }
        }

        private func publish(_ outcome: Ticket, of code: String, operation: Operation) async {
            switch outcome {
            case .refused, .none:
                guard await clearPending(holding: code, operation: operation) else { return }
            case let .youreIn(youreIn) where !youreIn.animate:
                guard await clearPending(holding: code, operation: operation) else { return }
            default:
                break
            }
            guard await isCurrent(operation) else { return }
            ticket = outcome
        }

        /// A different code is a different tear: the key made for the old one must
        /// not travel with the new one (the server would answer a mismatch).
        private func noteCode(_ code: String, operation: Operation) async -> Bool {
            let previous = try? await readPending()
            guard await isCurrent(operation) else { return false }
            if previous != code {
                tearKey = nil
            }
            return true
        }

        private func clearPending(operation: Operation) async -> Bool {
            await setPending(nil, operation: operation)
        }

        /// The check's clear: only the code it checked is deleted, never one written since (false: nothing published).
        private func clearPending(holding code: String, operation: Operation) async -> Bool {
            guard await isCurrent(operation) else { return false }
            slotWrites += 1
            do {
                guard try await store.clearPendingInviteCode(holding: code, generation: generation, matching: operation.generation),
                      await isCurrent(operation)
                else { return false }
                hasPendingCode = false
            } catch {
                log.record(.keychainWriteFailed(.pendingInvite, status: Self.status(of: error)))
            }
            return await isCurrent(operation)
        }

        /// Ownership is checked in the store at the synchronous Keychain write too: an obsolete operation
        /// queued on its actor cannot replace a newer code. A failed write keeps the slot and mirror as they were.
        private func setPending(_ code: String?, operation: Operation) async -> Bool {
            guard await isCurrent(operation) else { return false }
            slotWrites += 1
            do {
                let written = try await store.setPendingInviteCode(code, generation: generation, matching: operation.generation)
                guard written, await isCurrent(operation) else { return false }
                hasPendingCode = code != nil
            } catch {
                log.record(.keychainWriteFailed(.pendingInvite, status: Self.status(of: error)))
            }
            return await isCurrent(operation)
        }

        /// Reads the pending slot and mirrors it in `hasPendingCode`, unless a
        /// write landed while the read was waiting (the write's value stands).
        /// A failed read changes nothing.
        private func readPending() async throws -> String? {
            let writes = slotWrites
            let started = generation.current
            let code = try await store.pendingInviteCode()
            if writes == slotWrites, generation.isCurrent(started) {
                hasPendingCode = code != nil
            }
            return code
        }

        private func readPendingOrReport() async -> Result<String?, any Error> {
            do {
                return try await .success(readPending())
            } catch {
                log.record(.keychainWriteFailed(.pendingInvite, status: Self.status(of: error)))
                return .failure(error)
            }
        }

        private static func status(of error: any Error) -> OSStatus {
            (error as? KeychainError)?.status ?? errSecInternalError
        }
    }
}

/// The server's side of a check and a tear (out of the class body for its length, so `Session`'s types are spelled out).
extension Session.InviteCenter {
    /// `POST /v2/invites/check`, mapped to what the screen shows.
    private func check(_ code: String) async -> Session.Ticket {
        do {
            let answer = try await client.send(Backend.Endpoints.InviteCheck(code: code))
            if answer.usable, let face = answer.face {
                log.record(.inviteChecked(.usable))
                return .printing(face)
            }
            switch answer.reason {
            case .yours:
                log.record(.inviteChecked(.yours))
                return .youreIn(Session.YoureIn(invitedBy: answer.face?.from, serial: answer.face?.serial, redeemedOn: nil, animate: false))
            case .alreadyIn:
                log.record(.inviteChecked(.alreadyIn))
                return .none
            case .unknown, nil:
                log.record(.inviteChecked(.unreadable))
                return .waiting(.failed)
            }
        } catch let failure as Backend.Failure {
            let (ticket, outcome) = Self.ticket(for: failure)
            log.record(.inviteChecked(outcome))
            return ticket
        } catch {
            log.record(.inviteChecked(.failed))
            return .waiting(.failed)
        }
    }

    private static func ticket(for failure: Backend.Failure) -> (Session.Ticket, Session.InviteCheckOutcome) {
        switch failure.kind {
        case .inviteUsed: (.refused(nil, .used), .used)
        case .inviteExpired: (.refused(nil, .expired), .expired)
        case .inviteInvalid: (.refused(nil, .invalid), .invalid)
        case .offline: (.waiting(.offline), .offline)
        case let .rateLimited(retryAfter): (.waiting(.rateLimited(retryAfterSeconds: retryAfter.map { Int($0.components.seconds) })), .rateLimited)
        default: (.waiting(.failed), .failed)
        }
    }

    private func redeemPending() async -> Session.TearOutcome {
        guard let operation = await beginSignedInOperation() else { return .nothingToRedeem }
        guard case let .success(pending) = await readPendingOrReport(), await isCurrent(operation) else { return .failed }
        guard let pending else { return .nothingToRedeem }
        beginTear()
        guard let key = tearKey else { return .failed }
        do {
            let answer = try await client.send(Backend.Endpoints.InviteRedeem(code: pending, key: key))
            return await redeemed(answer, operation: operation)
        } catch let failure as Backend.Failure {
            guard await isCurrent(operation) else { return .failed }
            return await torn(failure, operation: operation)
        } catch {
            guard await isCurrent(operation) else { return .failed }
            log.record(.inviteTorn(.failed))
            return .failed
        }
    }

    private func redeemed(_ answer: Session.Redeemed, operation: Operation) async -> Session.TearOutcome {
        guard await clearPending(operation: operation) else { return .failed }
        tearKey = nil
        guard case let .signedIn(userID, _) = operation.session else { return .failed }
        await session.setAccess(answer.access.state, for: userID)
        guard await isCurrent(operation) else { return .failed }
        access = answer.access.state
        let youreIn = Session.YoureIn(
            invitedBy: answer.invitedBy, serial: answer.invite?.serial, redeemedOn: answer.invite?.redeemedOn, animate: true
        )
        ticket = .youreIn(youreIn)
        log.record(.inviteTorn(.yours))
        return .yours(youreIn)
    }

    private func torn(_ failure: Backend.Failure, operation: Operation) async -> Session.TearOutcome {
        switch failure.kind {
        case .inviteUsed:
            guard await clearPending(operation: operation) else { return .failed }
            tearKey = nil
            ticket = .refused(nil, .used)
            log.record(.inviteTorn(.used))
            return .used
        case .inviteExpired:
            guard await clearPending(operation: operation) else { return .failed }
            tearKey = nil
            ticket = .refused(nil, .expired)
            log.record(.inviteTorn(.refused))
            return .refused(.expired)
        case .inviteInvalid:
            guard await clearPending(operation: operation) else { return .failed }
            tearKey = nil
            ticket = .refused(nil, .invalid)
            log.record(.inviteTorn(.refused))
            return .refused(.invalid)
        case .offline, .timedOut, .transport:
            // no answer: the redeem may have landed, so the code and the key are kept; offline only when the phone is
            log.record(.inviteTorn(failure.kind == .offline ? .offline : .unanswered))
            return failure.kind == .offline ? .offline : .failed
        case let .rateLimited(retryAfter):
            log.record(.inviteTorn(.rateLimited))
            return .rateLimited(retryAfterSeconds: retryAfter.map { Int($0.components.seconds) })
        default:
            // A bug state (a mismatched key) or a server failure: the code is
            // kept, and the next touch-down makes a fresh key.
            tearKey = nil
            log.record(.inviteTorn(.failed))
            return .failed
        }
    }
}

extension Session {
    /// What a check came to, for the log.
    enum InviteCheckOutcome: Sendable, Equatable {
        case usable, yours, alreadyIn, used, expired, invalid, offline, rateLimited, failed, unreadable
    }

    /// What a tear came to, for the log. `unanswered`: no answer with the phone online, so the redeem may have landed
    /// and the code keeps its key. `failed`: the server refused or broke; the code is kept and the next tear makes a new key.
    enum InviteTearOutcome: Sendable, Equatable {
        case yours, used, refused, offline, rateLimited, unanswered, failed
    }
}
