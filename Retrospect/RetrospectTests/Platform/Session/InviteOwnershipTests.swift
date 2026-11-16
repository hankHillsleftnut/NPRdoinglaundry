import Foundation
@testable import Retrospect
import Testing

/// Holds endpoint answers, not invite behavior: the center, Keychain store, live source and typing queue are real.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct InviteOwnershipTests {
    private static let olderCode = "7KQ2M9XD4RTAB"
    private static let newerCode = "8MR3N5YE6SVCD"
    private static let olderFace = Session.TicketFace(from: "priya", kind: .member, serial: 412, issuedOn: "2026-10-19")
    private static let newerFace = Session.TicketFace(from: "ana", kind: .member, serial: 413, issuedOn: "2026-10-20")

    enum OldAnswer: Sendable, CaseIterable {
        case live, notLive, offline, limited
    }

    private func answer(_ old: OldAnswer) -> Result<Backend.Endpoints.InvitePreview.Preview, Backend.Failure> {
        switch old {
        case .live: .success(.init(live: true, face: Self.olderFace))
        case .notLive: .success(.init(live: false, face: nil))
        case .offline: .failure(Backend.Failure(.offline))
        case .limited: .failure(Backend.Failure(.rateLimited(retryAfter: .seconds(60))))
        }
    }

    private struct Harness {
        let session: SessionHarness
        let backend: ScriptedBackend
        let center: Session.InviteCenter
        let source: LiveInviteSource
    }

    private func harness() throws -> Harness {
        let h = try SessionHarness(stored: nil)
        let backend = ScriptedBackend()
        let center = Session.InviteCenter(store: h.store, client: backend, session: h.manager, log: h.recorder)
        let store = h.store
        let source = LiveInviteSource(center: center, pendingCode: { try? await store.pendingInviteCode() }, onBegin: {})
        return Harness(session: h, backend: backend, center: center, source: source)
    }

    private func pending(_ h: SessionHarness) async throws -> String? {
        try await h.store.pendingInviteCode()
    }

    private func waitForGate(_ gate: Gate) async throws {
        while gate.waiting == 0, !Task.isCancelled {
            await Task.yield()
        }
        try #require(gate.waiting == 1, "the real center did not reach the held endpoint")
    }

    private func model(_ source: LiveInviteSource) -> InviteModel {
        InviteModel(phase: .typed, source: source, signIn: ScriptedInviteSource(), signedOut: true, sleep: { _ in })
    }

    @Test("an older signed-out preview cannot overwrite or publish over a newer external invite", arguments: OldAnswer.allCases)
    func newerExternalLinkWins(_ oldAnswer: OldAnswer) async throws {
        let fixture = try harness()
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(oldAnswer), .success(.init(live: true, face: Self.newerFace))])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: gate)
        let older = Task { await fixture.source.type(code: Self.olderCode) }
        try await waitForGate(gate)

        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: nil)
        await fixture.center.received(code: Self.newerCode)
        let newerTicket = fixture.center.ticket
        #expect(try await pending(fixture.session) == Self.newerCode)
        #expect(fixture.center.previewFace == Self.newerFace)

        gate.open()
        _ = await older.value
        #expect(try await pending(fixture.session) == Self.newerCode)
        #expect(fixture.center.hasPendingCode)
        #expect(fixture.center.previewFace == Self.newerFace)
        #expect(fixture.center.ticket == newerTicket, "the old answer cannot replace the newer link's state")
        #expect(fixture.backend.sent(Backend.Endpoints.InvitePreview.self).map(\.code) == [Self.olderCode, Self.newerCode])
        #expect(fixture.backend.sent(Backend.Endpoints.InviteRedeem.self).isEmpty)
    }

    @Test("a newer whole-code edit owns typing before its queued preview starts, even with the same characters", arguments: [false, true])
    func newerTypedCodeWinsBeforeItsAnswer(sameCharacters: Bool) async throws {
        let fixture = try harness()
        let newerCode = sameCharacters ? Self.olderCode : Self.newerCode
        let newerFace = sameCharacters ? Self.olderFace : Self.newerFace
        let olderGate = Gate()
        let newerGate = Gate()
        defer { olderGate.open(); newerGate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live), .success(.init(live: true, face: newerFace))])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: olderGate)
        let page = model(fixture.source)
        page.setCode(Self.olderCode)
        let older = Task { await page.submitTyped() }
        try await waitForGate(olderGate)

        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: newerGate)
        if sameCharacters {
            page.setCode("8MR")
        }
        #expect(page.paste([newerCode]))
        let newer = Task { await page.submitTyped() }
        olderGate.open()
        await older.value
        try await waitForGate(newerGate)
        #expect(try await pending(fixture.session) == nil, "the obsolete live response must not become a pending code even briefly")
        #expect(!fixture.center.hasPendingCode)
        #expect(fixture.center.previewFace == nil)
        #expect(fixture.center.ticket == .none)
        #expect(page.phase == .typed)
        #expect(page.notice == nil)
        #expect(page.tiles == newerCode)

        newerGate.open()
        await newer.value
        #expect(try await pending(fixture.session) == newerCode)
        #expect(fixture.center.previewFace == newerFace)
        #expect(fixture.center.ticket == .promised(newerFace))
        #expect(page.phase == .promise)
        #expect(page.preview == newerFace)
        #expect(fixture.backend.sent(Backend.Endpoints.InvitePreview.self).map(\.code) == [Self.olderCode, newerCode])
    }

    @Test("a newer partial edit discards the old preview without requiring another request")
    func partialEditCancelsOldOwnership() async throws {
        let fixture = try harness()
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live)])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: gate)
        let page = model(fixture.source)
        page.setCode(Self.olderCode)
        let older = Task { await page.submitTyped() }
        try await waitForGate(gate)
        page.setCode("8MR")

        gate.open()
        await older.value
        #expect(try await pending(fixture.session) == nil)
        #expect(fixture.center.ticket == .none)
        #expect(fixture.center.previewFace == nil)
        #expect(page.phase == .typed)
        #expect(page.tiles == "8MR")
        #expect(page.notice == nil)
        #expect(fixture.backend.sent(Backend.Endpoints.InvitePreview.self).count == 1)
    }

    @Test("leaving typed entry for member or waitlist sign-in invalidates its pending preview", arguments: [false, true])
    func leavingTypingCancelsOldOwnership(waitlist: Bool) async throws {
        let fixture = try harness()
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live)])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: gate)
        let page = model(fixture.source)
        page.setCode(Self.olderCode)
        let older = Task { await page.submitTyped() }
        try await waitForGate(gate)
        if waitlist {
            page.openWaitlist()
        } else {
            page.memberSignIn()
        }

        gate.open()
        await older.value
        #expect(try await pending(fixture.session) == nil)
        #expect(fixture.center.ticket == .none)
        #expect(fixture.center.previewFace == nil)
        #expect(page.phase == .typed)
        #expect(page.notice == nil)
    }

    @Test("a signed-out preview cannot republish after sign-in clears a newer pending code")
    func clearedCodeCannotBeRestored() async throws {
        let fixture = try harness()
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live)])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: gate)
        let older = Task { await fixture.source.type(code: Self.olderCode) }
        try await waitForGate(gate)
        await fixture.source.keepForSignIn(code: Self.newerCode)
        fixture.backend.script(Backend.Endpoints.InviteCheck.self, [.success(.init(usable: false, reason: .alreadyIn, face: nil))])
        try await fixture.session.manager.install(SessionHarness.signedIn)
        await fixture.center.afterSignIn()
        #expect(try await pending(fixture.session) == nil)
        #expect(fixture.center.ticket == .none)

        gate.open()
        _ = await older.value
        #expect(try await pending(fixture.session) == nil)
        #expect(!fixture.center.hasPendingCode)
        #expect(fixture.center.previewFace == nil)
        #expect(fixture.center.ticket == .none)
        #expect(fixture.backend.sent(Backend.Endpoints.InviteCheck.self).compactMap { $0.body?.code } == [Self.newerCode])
    }

    @Test("a session transition alone rejects an outstanding signed-out preview")
    func signInInvalidatesPreviewWithoutWatcher() async throws {
        let fixture = try harness()
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live)])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: gate)
        let older = Task { await fixture.source.type(code: Self.olderCode) }
        try await waitForGate(gate)
        try await fixture.session.manager.install(SessionHarness.signedIn)

        gate.open()
        _ = await older.value
        #expect(try await pending(fixture.session) == nil)
        #expect(fixture.center.previewFace == nil)
        #expect(fixture.center.ticket == .none)
    }

    @Test("cancelling the outstanding caller does not publish a failed ticket")
    func cancelledPreviewPublishesNothing() async throws {
        let fixture = try harness()
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live)])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: gate)
        let older = Task { await fixture.source.type(code: Self.olderCode) }
        try await waitForGate(gate)
        older.cancel()
        _ = await older.value
        #expect(try await pending(fixture.session) == nil)
        #expect(fixture.center.previewFace == nil)
        #expect(fixture.center.ticket == .none)
    }

    @Test("a newer link during a signed-in check is checked once and cannot be cleared by the old refusal")
    func newerLinkDuringSignedInCheckWins() async throws {
        let fixture = try harness()
        try await fixture.session.manager.install(SessionHarness.signedIn)
        await fixture.source.keepForSignIn(code: Self.olderCode)
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InviteCheck.self, [
            .failure(Backend.Failure(.inviteUsed)), .success(.init(usable: true, reason: nil, face: Self.newerFace)),
        ])
        fixture.backend.hold(Backend.Endpoints.InviteCheck.self, behind: gate)
        let older = Task { await fixture.center.afterSignIn() }
        try await waitForGate(gate)
        fixture.backend.hold(Backend.Endpoints.InviteCheck.self, behind: nil)
        let newer = Task { await fixture.center.received(code: Self.newerCode) }
        while try await pending(fixture.session) != Self.newerCode, !Task.isCancelled {
            await Task.yield()
        }

        gate.open()
        await older.value
        await newer.value
        #expect(try await pending(fixture.session) == Self.newerCode)
        #expect(fixture.center.ticket == .printing(Self.newerFace))
        #expect(fixture.backend.sent(Backend.Endpoints.InviteCheck.self).compactMap { $0.body?.code } == [Self.olderCode, Self.newerCode])
    }

    @Test("an older tear response cannot clear or publish over a newer invite")
    func newerCodeSurvivesOldTear() async throws {
        let fixture = try harness()
        try await fixture.session.manager.install(SessionHarness.signedIn)
        await fixture.source.keepForSignIn(code: Self.olderCode)
        let gate = Gate()
        defer { gate.open() }
        let redeemed = try Backend.Coding.decoder.decode(Backend.Envelope<Session.Redeemed>.self, from: Fixtures.data("00", "redeem.response")).data
        fixture.backend.script(Backend.Endpoints.InviteRedeem.self, [.success(redeemed)])
        fixture.backend.hold(Backend.Endpoints.InviteRedeem.self, behind: gate)
        let older = Task { await fixture.source.tear() }
        try await waitForGate(gate)
        fixture.backend.script(Backend.Endpoints.InviteCheck.self, [.success(.init(usable: true, reason: nil, face: Self.newerFace))])
        await fixture.center.received(code: Self.newerCode)

        gate.open()
        #expect(await older.value == .failed)
        #expect(try await pending(fixture.session) == Self.newerCode)
        #expect(fixture.center.ticket == .printing(Self.newerFace))
        #expect(fixture.session.stored()?.access == .member)
        #expect(fixture.backend.sent(Backend.Endpoints.InviteRedeem.self).compactMap { $0.body?.code } == [Self.olderCode])
    }

    @Test("a pending check overlapping a signed-in typed check waits for it: it cannot clear or answer over the typed code", arguments: [true, false])
    func pendingCheckYieldsToTypedCheck(usable: Bool) async throws {
        let fixture = try harness()
        try await fixture.session.manager.install(SessionHarness.signedIn)
        await fixture.source.keepForSignIn(code: Self.olderCode)
        let gate = Gate()
        defer { gate.open() }
        // The second answer is what the older code's check would get: a refusal, which clears the slot.
        fixture.backend.script(Backend.Endpoints.InviteCheck.self, [
            usable ? .success(.init(usable: true, reason: nil, face: Self.newerFace)) : .failure(Backend.Failure(.inviteInvalid)),
            .failure(Backend.Failure(.inviteUsed)),
        ])
        fixture.backend.hold(Backend.Endpoints.InviteCheck.self, behind: gate)
        let typed = Task { await fixture.source.type(code: Self.newerCode) }
        try await waitForGate(gate)
        let retry = Task { await fixture.center.afterSignIn() }
        for _ in 0 ..< 50 {
            await Task.yield()
        }
        #expect(gate.waiting == 1, "the pending check sends nothing while the typed check is in flight")

        gate.open()
        _ = await typed.value
        await retry.value
        #expect(try await pending(fixture.session) == (usable ? Self.newerCode : Self.olderCode))
        #expect(fixture.center.hasPendingCode)
        #expect(fixture.center.ticket == (usable ? .printing(Self.newerFace) : .refused(nil, .invalid)))
        #expect(fixture.backend.sent(Backend.Endpoints.InviteCheck.self).compactMap { $0.body?.code } == [Self.newerCode])
    }

    @Test("the pending check's clear deletes only the code it checked, and only for the current generation")
    func clearIsCompareAndDelete() async throws {
        let store = try harness().session.store
        let generation = Session.InviteGeneration()
        let current = generation.current
        try await store.setPendingInviteCode(Self.newerCode)
        #expect(try await !store.clearPendingInviteCode(holding: Self.olderCode, generation: generation, matching: current))
        #expect(try await !store.clearPendingInviteCode(holding: Self.newerCode, generation: generation, matching: current + 1))
        #expect(try await store.pendingInviteCode() == Self.newerCode)
        #expect(try await store.clearPendingInviteCode(holding: Self.newerCode, generation: generation, matching: current))
        #expect(try await store.pendingInviteCode() == nil)
    }

    @Test("queued typed B cannot start after leaving held A for member or waitlist sign-in", arguments: [false, true])
    func queuedTypingEndsAtSignInDeparture(waitlist: Bool) async throws {
        let fixture = try harness()
        let gate = Gate()
        defer { gate.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live), .success(.init(live: true, face: Self.newerFace))])
        fixture.backend.hold(Backend.Endpoints.InvitePreview.self, behind: gate)
        let page = model(fixture.source)
        page.setCode(Self.olderCode)
        let older = Task { await page.submitTyped() }
        try await waitForGate(gate)
        #expect(page.paste([Self.newerCode]))
        let queued = try #require(page.typing.typedPending?.task)
        if waitlist {
            page.openWaitlist()
        } else {
            page.memberSignIn()
        }
        gate.open()
        await older.value
        await queued.value
        #expect(fixture.backend.sent(Backend.Endpoints.InvitePreview.self).map(\.code) == [Self.olderCode])
        #expect(try await pending(fixture.session) == nil)
        #expect(fixture.center.ticket == .none)
        #expect(fixture.center.previewFace == nil)
        #expect(page.phase == .typed)
        #expect(page.notice == nil)
    }

    @Test("a scheduled eight-character debounce cannot start after a sign-in departure", arguments: [false, true])
    func scheduledTypingEndsAtSignInDeparture(waitlist: Bool) async throws {
        let fixture = try harness()
        let rest = Gate()
        defer { rest.open() }
        fixture.backend.script(Backend.Endpoints.InvitePreview.self, [answer(.live)])
        let page = InviteModel(
            phase: .typed, source: fixture.source, signIn: ScriptedInviteSource(), signedOut: true,
            sleep: { _ in try? await rest.wait() }
        )
        page.shortCodesMinted = true
        let code = String(Self.olderCode.prefix(8))
        for length in 1 ... code.count {
            page.setCode(String(code.prefix(length)))
        }
        let settling = try #require(page.typing.settling)
        try await waitForGate(rest)
        if waitlist {
            page.openWaitlist()
        } else {
            page.memberSignIn()
        }
        rest.open()
        await settling.value
        await page.typing.typedChecks?.value
        #expect(fixture.backend.sent(Backend.Endpoints.InvitePreview.self).isEmpty)
        #expect(try await pending(fixture.session) == nil)
        #expect(fixture.center.ticket == .none)
        #expect(page.phase == .typed)
    }

    @Test("a tear held at the actual access mutation cannot apply A's access to newly installed B")
    func tearAccessMutationChecksCurrentAccount() async throws {
        let fixture = try harness()
        try await fixture.session.manager.install(SessionHarness.signedIn)
        await fixture.source.keepForSignIn(code: Self.olderCode)
        let gate = Gate()
        defer { gate.open() }
        await fixture.session.manager.holdAccessMutation { try? await gate.wait() }
        let redeemed = try Backend.Coding.decoder.decode(Backend.Envelope<Session.Redeemed>.self, from: Fixtures.data("00", "redeem.response")).data
        fixture.backend.script(Backend.Endpoints.InviteRedeem.self, [.success(redeemed)])
        let older = Task { await fixture.source.tear() }
        try await waitForGate(gate)
        let replacement = Session.Credentials(
            accessToken: "replacement-access", accessTokenExpiresAt: SessionHarness.signedIn.accessTokenExpiresAt,
            refreshToken: "replacement-refresh", userID: "replacement-account", access: .waitlisted
        )
        try await fixture.session.manager.install(replacement)
        #expect(fixture.session.stored() == replacement)
        gate.open()
        #expect(await older.value == .failed)
        #expect(fixture.session.stored() == replacement)
        #expect(await fixture.session.manager.signedInCredentials == replacement)
        #expect(await fixture.session.manager.state == .signedIn(userID: replacement.userID, access: .waitlisted))
        #expect(fixture.backend.sent(Backend.Endpoints.InviteRedeem.self).compactMap { $0.body?.code } == [Self.olderCode])
    }
}
