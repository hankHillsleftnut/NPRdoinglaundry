import Foundation
import Observation

extension Session {
    /// A code as the person has it, made canonical: uppercase, no spaces or
    /// dashes, Crockford base32 with `I`/`L` read as `1` and `O` as `0`, and
    /// exactly 8 characters (codes made from now on, F161) or 13 (every code
    /// made before, which keep working). The two are told apart by length
    /// alone. Anything else isn't a code and is never sent.
    enum InviteCode {
        static let shortLength = 8
        static let longLength = 13
        static let alphabet = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

        static func isWhole(_ count: Int) -> Bool {
            count == shortLength || count == longLength
        }

        static func normalise(_ raw: String) -> String? {
            let cleaned = raw.uppercased().compactMap { character -> Character? in
                switch character {
                case " ", "-": nil
                case "I", "L": "1"
                case "O": "0"
                default: character
                }
            }
            guard isWhole(cleaned.count), cleaned.allSatisfy(alphabet.contains) else { return nil }
            return String(cleaned)
        }
    }

    /// Why the ticket can't be used.
    enum Refusal: Sendable, Equatable {
        case used, expired, invalid
    }

    /// Why the ticket is waiting rather than printed: the code is kept and
    /// the check runs again on the next active scene or connection.
    enum Wait: Sendable, Equatable {
        case offline
        case rateLimited(retryAfterSeconds: Int?)
        case failed
    }

    /// The "you're in" moment: who vouched, and the stub's number and date.
    struct YoureIn: Sendable, Equatable {
        let invitedBy: String?
        let serial: Int?
        let redeemedOn: String?
        /// False for a relaunch between the tear and "begin": shown, not torn again.
        let animate: Bool
    }

    /// What the invite screen shows.
    enum Ticket: Sendable, Equatable {
        /// Nothing to show: no pending code, or the person is already in.
        case none
        /// The code can be redeemed now: the ticket prints with this face.
        case printing(TicketFace)
        /// The code can't be used; the face when the server gave one.
        case refused(TicketFace?, Refusal)
        /// Checked later: the code is kept.
        case waiting(Wait)
        case youreIn(YoureIn)
        /// Typed while signed out (change 39): the public door says the code is live, so it is kept and waits for
        /// sign-in, when it is checked like a link's. The face is who kept the place, when the door gave one.
        /// A courtesy for the screen and nothing more: it lets nobody in.
        case promised(TicketFace?)
    }

    /// What a tear came to.
    enum TearOutcome: Sendable, Equatable {
        case yours(YoureIn)
        /// Someone else used it meanwhile; the code is gone.
        case used
        /// It expired, or was never a code; the code is gone.
        case refused(Refusal)
        /// Nothing changed: the code and the tear's key are kept for the next try.
        case offline
        case rateLimited(retryAfterSeconds: Int?)
        case failed
        /// No pending code to redeem.
        case nothingToRedeem
    }

    /// What the invite screens read to know whether a code is waiting (PI1's
    /// root: signed out with a code shows the ticket's page). `InviteCenter`
    /// implements it; screens fake it.
    @MainActor
    protocol InvitePending: AnyObject {
        /// True while a code waits in the pending slot: from a link, or typed
        /// and usable, until the tear spends it or the server drops it. The slot
        /// belongs to the phone, not the person, so a sign-out keeps it.
        var hasPendingCode: Bool { get }
    }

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
            guard let operation = await beginOperation() else { return }
            guard let code = InviteCode.normalise(raw) else {
                ticket = .refused(nil, .invalid)
                return
            }
            guard await noteCode(code, operation: operation), await setPending(code, operation: operation) else { return }
            log.record(.inviteReceived)
            if case .signedIn = operation.session {
                previewFace = nil
                await afterSignIn()
            } else {
                let face = await preview(code: code)
                guard await isCurrent(operation) else { return }
                previewFace = face
            }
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
            guard let operation = await beginOperation(), let code = InviteCode.normalise(raw), await noteCode(code, operation: operation) else { return }
            _ = await setPending(code, operation: operation)
        }

        /// An edit owns the intent immediately, even while its check is queued behind an older one.
        func invalidateTypedCheck() {
            generation.advance()
        }

        func type(code raw: String) async {
            guard let operation = await beginOperation() else { return }
            guard let code = InviteCode.normalise(raw) else {
                ticket = .refused(nil, .invalid)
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

        /// `joining`: the pending check is not a new intent. It joins whichever is current once the session is read,
        /// and never takes it from a typed code, a link or a tear in flight (their results would be dropped) nor is
        /// lost to the sign-in it follows; a later intent or a departure still ends it.
        private func beginOperation(joining: Bool = false) async -> Operation? {
            let started = joining ? nil : generation.advance()
            let state = await session.state
            guard started.map(generation.isCurrent) ?? true, !Task.isCancelled else { return nil }
            apply(state)
            return Operation(generation: generation.current, session: state)
        }

        private func beginSignedInOperation(joining: Bool = false) async -> Operation? {
            guard let operation = await beginOperation(joining: joining), case .signedIn = operation.session else { return nil }
            return operation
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
                generation.advance()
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
                guard let operation = await beginSignedInOperation(joining: true) else { return }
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
                await publish(outcome, operation: operation)
                return
            }
        }

        private func publish(_ outcome: Ticket, operation: Operation) async {
            switch outcome {
            case .refused, .none:
                guard await clearPending(operation: operation) else { return }
            case let .youreIn(youreIn) where !youreIn.animate:
                guard await clearPending(operation: operation) else { return }
            default:
                break
            }
            guard await isCurrent(operation) else { return }
            ticket = outcome
        }

        /// `POST /v2/invites/check`, mapped to what the screen shows.
        private func check(_ code: String) async -> Ticket {
            do {
                let answer = try await client.send(Backend.Endpoints.InviteCheck(code: code))
                if answer.usable, let face = answer.face {
                    log.record(.inviteChecked(.usable))
                    return .printing(face)
                }
                switch answer.reason {
                case .yours:
                    log.record(.inviteChecked(.yours))
                    return .youreIn(YoureIn(invitedBy: answer.face?.from, serial: answer.face?.serial, redeemedOn: nil, animate: false))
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

        private static func ticket(for failure: Backend.Failure) -> (Ticket, InviteCheckOutcome) {
            switch failure.kind {
            case .inviteUsed: (.refused(nil, .used), .used)
            case .inviteExpired: (.refused(nil, .expired), .expired)
            case .inviteInvalid: (.refused(nil, .invalid), .invalid)
            case .offline, .timedOut, .transport: (.waiting(.offline), .offline)
            case let .rateLimited(retryAfter): (.waiting(.rateLimited(retryAfterSeconds: retryAfter.map { Int($0.components.seconds) })), .rateLimited)
            default: (.waiting(.failed), .failed)
            }
        }

        private func redeemPending() async -> TearOutcome {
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

        private func redeemed(_ answer: Redeemed, operation: Operation) async -> TearOutcome {
            guard await clearPending(operation: operation) else { return .failed }
            tearKey = nil
            guard case let .signedIn(userID, _) = operation.session else { return .failed }
            await session.setAccess(answer.access.state, for: userID)
            guard await isCurrent(operation) else { return .failed }
            access = answer.access.state
            let youreIn = YoureIn(
                invitedBy: answer.invitedBy, serial: answer.invite?.serial, redeemedOn: answer.invite?.redeemedOn, animate: true
            )
            ticket = .youreIn(youreIn)
            log.record(.inviteTorn(.yours))
            return .yours(youreIn)
        }

        private func torn(_ failure: Backend.Failure, operation: Operation) async -> TearOutcome {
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
                log.record(.inviteTorn(.offline))
                return .offline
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

    /// What a check came to, for the log.
    enum InviteCheckOutcome: Sendable, Equatable {
        case usable, yours, alreadyIn, used, expired, invalid, offline, rateLimited, failed, unreadable
    }

    /// What a tear came to, for the log.
    enum InviteTearOutcome: Sendable, Equatable {
        case yours, used, refused, offline, rateLimited, failed
    }
}
