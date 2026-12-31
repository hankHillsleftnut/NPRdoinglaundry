import Foundation
@testable import Retrospect
import Testing

extension ContractFixtureTests {
    @Test func goalsReadFixturesDecodeAndNameTheDiagnosticRoute() throws {
        let full = try Backend.Coding.decoder.decode(Backend.Goals.ReadOut.self, from: data("04", "goals.read"))
        #expect(full.read?.lines.isEmpty == false)
        let empty = try Backend.Coding.decoder.decode(Backend.Goals.ReadOut.self, from: data("04", "goals.read.empty"))
        #expect(empty.read == nil)
        #expect(Platform.Diagnostics.Route(.goalsRead) == .goalsRead)
        try pathTemplatesAreDiagnosticRoutes()
        try errorFixtures()
    }

    @Test func goalsReadErrorsUseTheFailureTable() throws {
        let expected: [String: Flows.Failure] = [
            "invalid_request": .invalid,
            "not_found": .notFound,
            "idempotency_mismatch": .invalid,
            "upstream_timeout": .server,
            "upstream_unavailable": .server,
            "internal": .server,
        ]
        for (code, failure) in expected {
            let body = try Backend.Coding.decoder.decode(Backend.ErrorBody.self, from: data("04", "error.\(code)"))
            let mapped = Backend.Failure(body).flowFailure
            #expect(mapped == failure)
        }
        let limited = try Backend.Coding.decoder.decode(Backend.ErrorBody.self, from: data("04", "error.rate_limited"))
        #expect(Backend.Failure(limited).flowFailure == .rateLimited(retryAfterSeconds: limited.retryAfterSeconds))
    }

    @Test("the scoped contract 05 and 06 responses decode into the production endpoint models")
    func youResponses() throws {
        let responses: [String: (Data) throws -> Void] = [
            "portrait": Self.decodes(Backend.Endpoints.Portrait.Found.self),
            "portrait.v1": Self.decodes(Backend.Endpoints.Portrait.Found.self),
            "portrait.empty": Self.decodes(Backend.Endpoints.Portrait.Found.self),
            "understanding": Self.decodes(Backend.Endpoints.Understanding.Found.self),
            "understanding.dayone": Self.decodes(Backend.Endpoints.Understanding.Found.self),
            "node.answer.guess": Self.decodes(Backend.Endpoints.NodeByID.Found.self),
            "node.person": Self.decodes(Backend.Endpoints.NodeByID.Found.self),
            "node.theme": Self.decodes(Backend.Endpoints.NodeByID.Found.self),
            "source.record": Self.decodes(Backend.Endpoints.SourceByID.Found.self),
            "source.saved": Self.decodes(Backend.Endpoints.SourceByID.Found.self),
            "search.found.v1": Self.decodes(Backend.Endpoints.SearchYou.Found.self),
            "verdict.response": Self.decodes(Backend.You.Verdict.self),
            "verdict.response.notright": Self.decodes(Backend.You.Verdict.self),
        ]
        for (name, decode) in responses {
            try decode(data("05", name))
        }
        try Self.decodes(Backend.Endpoints.SourcesList.Found.self)(data("06", "sources"))
        try Self.decodes(Backend.Endpoints.SourcesList.Found.self)(data("06", "sources.minimal"))
    }
}

/// Every file in contracts 00–03's fixture folders decodes into its model or matches its
/// request shape (testing.md layer 4). The backend's zod schemas check the same files, so a
/// shape that drifts fails on both sides. A fixture nobody mapped fails here too.
struct ContractFixtureTests {
    typealias Journal = Flows.Journal
    typealias AppleBody = Backend.AppleSignInBody

    /// The repo's `docs/team/contracts/fixtures`, found from this file's place in the repo.
    /// PL0.1's shared `Fixtures` helper replaces this once it lands.
    static let root: URL = .init(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Flows
        .deletingLastPathComponent() // Platform
        .deletingLastPathComponent() // RetrospectTests
        .deletingLastPathComponent() // Retrospect
        .deletingLastPathComponent() // the repo
        .appendingPathComponent("docs/team/contracts/fixtures", isDirectory: true)

    // MARK: - Contract 02

    /// Response fixtures (the full envelope), each decoded as the type its door returns.
    static let journalResponses: [String: (Data) throws -> Void] = [
        "entries.today": decodes(Today.self),
        "entries.today.empty": decodes(Today.self),
        "entry.create.response": decodes(EntryBody.self),
        "entry.create.response.minimal": decodes(EntryBody.self),
        "entry": decodes(EntryBody.self),
        "entry.edit.response": decodes(EntryBody.self),
        "entry.delete": decodes(Deleted.self),
        "entries.list": decodes(EntryPage.self),
        "entries.list.last": decodes(EntryPage.self),
        "entries.list.titled": decodes(EntryPage.self),
        "entries.search": decodes(EntryPage.self),
        "entries.search.empty": decodes(EntryPage.self),
        "entries.search.astral": decodes(EntryPage.self),
        "brief.latest.v1": decodes(LatestBrief.self),
        "brief.latest.v2": decodes(LatestBrief.self),
        "brief.latest.quiet": decodes(LatestBrief.self),
        "brief.latest.none": decodes(LatestBrief.self),
        "brief.latest.off": decodes(LatestBrief.self),
        "brief.latest.making": decodes(LatestBrief.self),
        "briefs.list": decodes(BriefPage.self),
        "briefs.list.last": decodes(BriefPage.self),
        "briefs.enabled.response": decodes(Backend.Endpoints.SetBriefEnabled.Response.self),
        "guesses": decodes(Guesses.self),
        "guesses.minimal": decodes(Guesses.self),
        "guesses.silent": decodes(Guesses.self),
        "guess.answer": decodes(Answer.self),
        "guess.answer.declined": decodes(Answer.self),
        "guess.answer.expired": decodes(Answer.self),
        "guess.why": decodes(Journal.Guess.self),
        "took": decodes(Journal.Took.self),
        "took.waiting": decodes(Journal.Took.self),
        "correction.applied": decodes(Journal.CorrectionOutcome.self),
        "correction.confirm": decodes(Journal.CorrectionOutcome.self),
        "correction.ask": decodes(Journal.CorrectionOutcome.self),
        "correction.not": decodes(Journal.CorrectionOutcome.self),
        "correction.confirm.response": decodes(Journal.CorrectionOutcome.self),
        "conversation.response": decodes(ConversationAnswer.self),
        "conversation.response.silent": decodes(ConversationAnswer.self),
        // 24b: the threads doors (contract 02 §2b), into the production endpoint models
        "thread.send.response": decodes(Backend.Endpoints.JournalSend.Sent.self),
        "thread.send.response.same": decodes(Backend.Endpoints.JournalSend.Sent.self),
        "thread.get": decodes(Backend.Endpoints.ThreadByID.Found.self),
        "threads.list": decodes(Backend.Endpoints.ThreadsList.Listed.self),
        "thread.reply": decodes(Backend.Endpoints.ThreadReply.Answered.self),
        "thread.reply.silent": decodes(Backend.Endpoints.ThreadReply.Answered.self),
        // the brain's citation kinds (T-threads); a list, not a door
        "citation-kinds": { _ = try JSONDecoder.contract.decode(CitationKindsFixture.self, from: $0) },
    ]

    /// Request fixtures (the bare body): exact key sets, plus the typed fields decoded.
    static let journalRequests: [String: (Data) throws -> Void] = [
        "entry.create.request": request(EntryCreate.self, required: ["text", "kind", "clientEntryId", "createdAt"]),
        "entry.create.request.voice": request(EntryCreate.self, required: ["text", "kind", "clientEntryId", "createdAt"]),
        "entry.edit.request": request(TextOnly.self, required: ["text"]),
        "briefs.enabled.request": request(Enabled.self, required: ["enabled"]),
        "guess.answer.request": request(Verdict.self, required: ["verdict"]),
        "correction.request": request(Correction.self, required: ["text"], optional: ["about"]),
        "correction.request.minimal": request(Correction.self, required: ["text"], optional: ["about"]),
        "correction.confirm.request": request(CorrectionConfirm.self, required: ["kind", "id", "mode"], optional: ["note"]),
        "conversation.request": request(ConversationSend.self, required: ["text", "clientTurnId", "createdAt"]),
        "thread.send.request": request(Backend.Endpoints.JournalSend.Body.self, required: ["clientMessageId", "kind", "text", "createdAt"]),
    ]

    // MARK: - Contract 00

    static let platformResponses: [String: (Data) throws -> Void] = [
        "auth.response": decodes(Backend.AuthResponse.self),
        "auth.response.waitlisted": decodes(Backend.AuthResponse.self),
        "signout.response": decodes(Backend.SignedOut.self),
        "access.waitlisted": decodes(Session.AccessInfo.self),
        "access.member": decodes(Session.AccessInfo.self),
        "waitlist.response": decodes(Session.OnWaitlist.self),
        "public-waitlist.response": decodes(Received.self),
        "redeem.response": decodes(Session.Redeemed.self),
        "redeem.response.minimal": decodes(Session.Redeemed.self),
        "redeem.response.alreadyin": decodes(Session.Redeemed.self),
        "invites-mine": decodes(Session.InvitesMine.self),
        "meta": decodes(Meta.self),
        "diagnostics.response": decodes(Backend.Endpoints.SendReport.Receipt.self),
        "events.response": decodes(Backend.Endpoints.SendEvents.Answer.self),
    ]

    static let platformRequests: [String: (Data) throws -> Void] = [
        "auth-apple.request": request(AppleBody.self, required: ["identityToken", "authorizationCode", "rawNonce"], optional: ["fullName", "email"]),
        "auth-apple.request.minimal": request(AppleBody.self, required: ["identityToken", "authorizationCode", "rawNonce"], optional: ["fullName", "email"]),
        "auth-google.request": request(GoogleSignIn.self, required: ["idToken", "rawNonce"]),
        "refresh.request": request(Backend.RefreshTokenBody.self, required: ["refreshToken"]),
        "signout.request": request(Backend.RefreshTokenBody.self, required: ["refreshToken"]),
        "waitlist.request": request(Backend.WaitlistBody.self, required: [], optional: ["reason"]),
        "public-waitlist.request": request(PublicWaitlist.self, required: ["email", "name", "website"], optional: ["reason"]),
        "redeem.request": request(Backend.InviteCodeBody.self, required: ["code"]),
        "diagnostics.request": request(Platform.Diagnostics.Report.self, required: reportFields),
        "diagnostics.request.minimal": request(Platform.Diagnostics.Report.self, required: reportFields),
        // §5b: the report's own events, a few at a time.
        "events.request": request(Backend.Endpoints.SendEvents.Batch.self, required: ["sessionId", "events"]),
        // §5c: the note to us; the app's endpoint comes with its sheet.
        "feedback.request": request(FeedbackNote.self, required: ["id", "words"], optional: ["about", "screen"]),
        // The closed id lists the report may carry, shared with the backend (DG.1, DG.4).
        "diagnostics.ids": request(DiagnosticsIds.self, required: ["routes", "screens", "sheets", "controls", "failures"]),
        // Every mounted `/v2` route, method and template (BE.doorlist); the backend holds it equal to its router.
        "doors": request(DoorList.self, required: ["doors"]),
    ]

    // MARK: - Contracts 01 and 03

    typealias Podcasts = Backend.Podcasts
    typealias FirstRunAnswer = Backend.Endpoints.OnboardingAnswer

    /// Every non-error fixture in folder 01, including mirrors for the later doors.
    static let firstRunFixtures: [String: (Data) throws -> Void] = [
        "answer.create.request": request(FirstRunAnswer.Body.self, required: ["questionKey", "text", "given", "clientEntryId", "createdAt"]),
        "answer.create.request.skipped": request(FirstRunAnswer.Body.self, required: ["questionKey", "text", "given", "clientEntryId", "createdAt"]),
        "answer.create.response": decodes(FirstRunAnswer.Saved.self),
        "onboarding.complete.response": decodes(Backend.Endpoints.OnboardingComplete.Completed.self),
        "episode.first": decodes(Backend.Endpoints.EpisodeByID.Found.self),
        "episode.first.minimal": decodes(Backend.Endpoints.EpisodeByID.Found.self),
        "answers.list": decodes(AnswersList.self),
        "answers.list.empty": decodes(AnswersList.self),
        "device.register.request": request(DeviceRegister.self, required: ["token", "environment", "appVersion"]),
        "entitlement.active-monthly": decodes(Entitlement.self),
        "entitlement.active-trial": decodes(Entitlement.self),
        "entitlement.inactive": decodes(Entitlement.self),
        "goals.candidates": decodes(GoalCandidates.self),
        "goals.candidates.empty": decodes(GoalCandidates.self),
        "invite.check.request": request(Backend.InviteCodeBody.self, required: ["code"]),
        "invite.check.alreadyin": decodes(Session.InviteCheck.self),
        "invite.check.usable": decodes(Session.InviteCheck.self),
        "invite.check.yours": decodes(Session.InviteCheck.self),
        "invite.preview.live": decodes(Backend.Endpoints.InvitePreview.Preview.self),
        "invite.preview.notlive": decodes(Backend.Endpoints.InvitePreview.Preview.self),
        "invite.redeem.request": request(Backend.InviteCodeBody.self, required: ["code"]),
        "invite.redeem.response": decodes(Session.Redeemed.self),
        "job.create.request": request(JobCreate.self, required: ["kind"]),
        "job.failed": decodes(FirstJob.self),
        "job.first.none": decodes(FirstJob.self),
        "job.quiet": decodes(FirstJob.self),
        "job.reading": decodes(FirstJob.self),
        "job.ready": decodes(FirstJob.self),
        "job.voicing": decodes(FirstJob.self),
        "job.writing": decodes(FirstJob.self),
        "knows-you.better": decodes(KnowsYou.self),
        "knows-you.little": decodes(KnowsYou.self),
        "knows-you.well": decodes(KnowsYou.self),
        "push.episode-ready": request(EpisodePush.self, required: ["aps", "kind", "id", "noteId", "path"]),
        "question.keys": request(QuestionKeys.self, required: ["keys"]),
        "question.keys.retired": request(QuestionKeys.self, required: ["keys"]),
        "source.connect.account": decodes(SourceAccount.self),
        "source.connect.ondevice.request": request(SourceGrant.self, required: ["granted"]),
        "source.connect.ondevice.response": decodes(SourceConnected.self),
        "sources.list": decodes(SourcesList.self),
        "sources.list.minimal": decodes(SourcesList.self),
    ]

    /// Folder 03's fixtures for the library and episode doors.
    static let podcastFixtures: [String: (Data) throws -> Void] = [
        "podcasts.library": decodes(Podcasts.Library.self),
        "podcasts.library.empty": decodes(Podcasts.Library.self),
        "podcasts.library.making": decodes(Podcasts.Library.self),
        "podcasts.library.page2": decodes(Podcasts.Library.self),
        "podcasts.library.quiet": decodes(Podcasts.Library.self),
        "episode.v2": decodes(Backend.Endpoints.EpisodeByID.Found.self),
        "episode.legacy": decodes(Backend.Endpoints.EpisodeByID.Found.self),
        "episode.noaudio": decodes(Backend.Endpoints.EpisodeByID.Found.self),
        "episode.timed": decodes(Backend.Endpoints.EpisodeByID.Found.self),
        "brief.byid": decodes(BriefByID.self),
        "claim.asked.hypothesis": decodes(ClaimBody.self),
        "claim.asked.why": decodes(ClaimBody.self),
        "claim.stated": decodes(ClaimBody.self),
        "feedback.request": request(FeedbackRequest.self, required: ["clientFeedbackId", "verdict", "text", "given"]),
        "feedback.response": decodes(FeedbackResponse.self),
        "job.made": decodes(PodcastJob.self),
        "job.quiet": decodes(PodcastJob.self),
        "job.running": decodes(PodcastJob.self),
        "push.episode-ready": request(EpisodePush.self, required: ["aps", "kind", "episodeId", "path"]),
    ]

    @Test("every non-error fixture in contracts 01 and 03 is mapped and decodes")
    func firstRunAndPodcastFixtures() throws {
        for (folder, checks) in [("01", Self.firstRunFixtures), ("03", Self.podcastFixtures)] {
            try checkFolder(folder, responses: checks, requests: [:])
        }
    }

    @Test("the timed and v2 episodes retain every line's start time")
    func episodeLineTimes() throws {
        for name in ["episode.timed", "episode.v2"] {
            let episode = try envelope(Backend.Endpoints.EpisodeByID.Found.self, "03", name).episode
            #expect(!episode.lines.isEmpty)
            #expect(episode.lines.allSatisfy { $0.startSeconds != nil })
        }
    }

    @Test("an answer's body is exactly the fixture's, so the bytes the outbox keeps are the contract's")
    func answerBodyIsTheFixture() throws {
        for name in ["answer.create.request", "answer.create.request.skipped"] {
            let bytes = try data("01", name)
            let body = try JSONDecoder.contract.decode(FirstRunAnswer.Body.self, from: bytes)
            let sent = try JSONSerialization.jsonObject(with: Backend.Coding.encoder.encode(body)) as? NSDictionary
            let fixture = try JSONSerialization.jsonObject(with: bytes) as? NSDictionary
            #expect(sent != nil && sent == fixture, "\(name)")
        }
        let skipped = try JSONDecoder.contract.decode(FirstRunAnswer.Body.self, from: data("01", "answer.create.request.skipped"))
        #expect(skipped.questionKey == .highLow && skipped.given == .skipped && skipped.text.isEmpty)
        let saved = try envelope(FirstRunAnswer.Saved.self, "01", "answer.create.response").answer
        #expect(saved.questionKey == .namePlace && saved.given == .voice)
        #expect(try envelope(Backend.Endpoints.OnboardingComplete.Completed.self, "01", "onboarding.complete.response").access.state == .member)
    }

    @Test("the library fixtures carry the hero, the items in order, an unknown kind kept as unknown, and what is coming")
    func libraryValues() throws {
        let library = try envelope(Podcasts.Library.self, "03", "podcasts.library")
        #expect(library.hero?.number == 6 && library.hero?.timing == .measured && library.hero?.hasAudio == true)
        #expect(library.upcoming == .nothing)
        #expect(library.nextCursor != nil)
        // Founder, 5 Nov: the newest item (a voiced brief) leads, the hero stays the newest episode, and the lead is not in items
        guard case let .brief(lead) = library.lead, case .brief = library.items.first, case .episode = library.items.last else {
            Issue.record("the library's lead and items didn't decode as brief … brief, episode")
            return
        }
        #expect(lead.date == "2026-10-20" && lead.durationSeconds == 248.0)
        #expect(!library.items.contains { if case let .brief(brief) = $0 { brief.id == lead.id } else { false } })

        let page2 = try envelope(Podcasts.Library.self, "03", "podcasts.library.page2")
        #expect(page2.hero == nil && page2.upcoming == nil && page2.nextCursor == nil)
        #expect(page2.items.last == .unknown, "an item of a kind this build doesn't know is kept as unknown, never failing the page")

        let empty = try envelope(Podcasts.Library.self, "03", "podcasts.library.empty")
        #expect(empty.hero == nil && empty.items.isEmpty && empty.upcoming == .nothing)
        guard case let .making(readyAt) = try envelope(Podcasts.Library.self, "03", "podcasts.library.making").upcoming else {
            Issue.record("making didn't decode as making")
            return
        }
        #expect(readyAt != nil)
        guard case let .quietWeek(line, nextAt) = try envelope(Podcasts.Library.self, "03", "podcasts.library.quiet").upcoming else {
            Issue.record("quiet didn't decode as quietWeek")
            return
        }
        #expect(!line.isEmpty && nextAt != nil)
    }

    @Test("the episode fixtures: v2 with chapters, lines and a guess; legacy with craft lines only; one without audio")
    func episodeValues() throws {
        let v2 = try envelope(Backend.Endpoints.EpisodeByID.Found.self, "03", "episode.v2").episode
        #expect(v2.chapters.map(\.index) == [0, 1, 2])
        #expect(v2.lines.map(\.register) == [.stated, .stated, .craft, .stated, .asked])
        #expect(v2.claims.last?.kind == .hypothesis && v2.claims.last?.guessId != nil)
        #expect(v2.madeFrom.map(\.kind) == [.entries, .calendar, .steps])
        #expect(v2.audio?.mimeType == "audio/mpeg" && v2.audio?.durationSeconds == 612.4)
        #expect(v2.feedback?.verdict == .more)

        let legacy = try envelope(Backend.Endpoints.EpisodeByID.Found.self, "03", "episode.legacy").episode
        #expect(legacy.chapters.isEmpty && legacy.claims.isEmpty && legacy.timing == .estimated)
        #expect(legacy.lines.allSatisfy { $0.register == .craft && $0.chapterIndex == -1 && $0.claimId == nil })

        let silent = try envelope(Backend.Endpoints.EpisodeByID.Found.self, "03", "episode.noaudio").episode
        #expect(!silent.hasAudio && silent.audio == nil && silent.lines.isEmpty && silent.description != nil)
    }

    @Test("contract 01's first-episode shape reads into the same episode: transcript as lines, chapters numbered in order")
    func firstEpisodeReadsAsAnEpisode() throws {
        let first = try envelope(Backend.Endpoints.EpisodeByID.Found.self, "01", "episode.first").episode
        #expect(first.kind == .first)
        #expect(first.hasAudio && first.audio != nil, "audio present means it has audio")
        #expect(first.timing == .unknown)
        #expect(first.chapters.map(\.index) == [0, 1])
        #expect(first.chapters.map(\.startSeconds) == [0, 31])
        #expect(first.lines.map(\.index) == [0, 1])
        #expect(first.lines.allSatisfy { $0.register == .craft })
        #expect(first.lines.map(\.chapterIndex) == [0, 1], "a timed transcript line takes the chapter it falls in")
        #expect(first.lines.map(\.startSeconds) == [0, 31])
        #expect(first.madeFrom.isEmpty && first.claims.isEmpty)

        let minimal = try envelope(Backend.Endpoints.EpisodeByID.Found.self, "01", "episode.first.minimal").episode
        #expect(minimal.chapters.isEmpty)
        #expect(minimal.lines.count == 1 && minimal.lines[0].startSeconds == nil && minimal.lines[0].chapterIndex == -1)
    }

    @Test("a podcasts value the app doesn't know decodes as unknown, never failing the episode or the page")
    func unknownPodcastValuesDecode() throws {
        let episode = try JSONDecoder.contract.decode(Podcasts.Episode.self, from: Data(#"""
        {"id":"e","kind":"special","title":"t","durationSeconds":1,"timing":"guessed","createdAt":"2026-10-21T13:02:11Z","hasAudio":false,
         "madeFrom":[{"kind":"tv","count":1}],"chapters":[],"claims":[{"id":"c","kind":"mood","register":"murmured","chapterIndex":0}],
         "lines":[{"index":0,"text":"t","chapterIndex":-1,"register":"aside"}],"feedback":{"verdict":"meh","at":"2026-10-21T13:02:11Z"}}
        """#.utf8))
        #expect(episode.kind == .unknown && episode.timing == .unknown)
        #expect(episode.madeFrom[0].kind == .unknown && episode.lines[0].register == .unknown)
        #expect(episode.claims[0].kind == .unknown && episode.claims[0].register == .unknown)
        #expect(episode.feedback?.verdict == .unknown)
        let library = try JSONDecoder.contract.decode(Podcasts.Library.self, from: Data(#"""
        {"hero":null,"upcoming":{"state":"later"},"items":[{"kind":"clip","clip":{}}],"nextCursor":null}
        """#.utf8))
        #expect(library.upcoming == .unknown && library.items == [.unknown])
        let broken = try JSONDecoder.contract.decode(Podcasts.Library.self, from: Data(#"""
        {"hero":null,"items":[{"kind":"episode","episode":{"id":"e"}},{"kind":"brief","brief":{"id":"b","date":"2026-10-20","title":"t","hasAudio":false}}],"nextCursor":null}
        """#.utf8))
        #expect(broken.items.first == .unknown, "an episode that doesn't read is skipped, never failing the page")
        guard case .brief = broken.items.last else {
            Issue.record("the readable brief beside a broken episode was lost")
            return
        }
        let answer = try JSONDecoder.contract.decode(FirstRunAnswer.Answer.self, from: Data(#"""
        {"id":"a","questionKey":"favourite.colour","text":"t","given":"sung","createdAt":"2026-10-21T13:02:11Z"}
        """#.utf8))
        #expect(answer.questionKey == .unknown && answer.given == .unknown)
    }

    @Test("every contract 02 fixture is mapped, and each one decodes or matches its request shape")
    func journalFixtures() throws {
        try checkFolder("02", responses: Self.journalResponses, requests: Self.journalRequests)
    }

    @Test("every contract 00 fixture is mapped, and each one decodes or matches its request shape")
    func platformFixtures() throws {
        try checkFolder("00", responses: Self.platformResponses, requests: Self.platformRequests)
    }

    @Test("every door the app calls is in the diagnostics route list, so a report can name it")
    func pathTemplatesAreDiagnosticRoutes() throws {
        let ids = try JSONDecoder.contract.decode(DiagnosticsIds.self, from: data("00", "diagnostics.ids"))
        // The signed-out preview is outside `/v2` and the account door records nothing: a report never names them.
        for path in Backend.PathTemplate.allCases where !Backend.unrecordedPaths.contains(path) {
            #expect(ids.routes.contains(path.rawValue), "\(path.rawValue) is missing from fixtures/00/diagnostics.ids.json")
        }
    }

    /// Door-labelled filenames use labels rather than codes; keep their body codes pinned independently.
    static let doorErrorCodes: [String: String] = [
        "error.notification.not_found": "not_found",
        "error.preview.spend_limited": "spend_limited",
        "error.share.goal_not_found": "not_found",
        "error.share.idempotency_mismatch": "idempotency_mismatch",
        "error.share.invalid_url": "invalid_request",
    ]

    @Test("every numbered folder's errors decode and map to a flow failure, including unknown codes")
    func errorFixtures() throws {
        let folders = try FileManager.default.contentsOfDirectory(atPath: Fixtures.root.path)
            .filter { $0.count == 2 && $0.allSatisfy(\.isNumber) }
            .sorted()
        #expect(!folders.isEmpty)
        for folder in folders {
            let names = try fixtureNames(folder).filter { $0.hasPrefix("error.") }
            #expect(!names.isEmpty)
            for name in names {
                let failure = try JSONDecoder.contract.decode(FailureEnvelope.self, from: data(folder, name))
                #expect(!failure.success)
                if folder == "07" {
                    #expect(Self.doorErrorCodes[name] == failure.error.code, "pin every door-labelled error")
                } else {
                    #expect(name == "error.\(failure.error.code)")
                }
                #expect(!failure.error.message.isEmpty)
                let timeoutException = ["00", "02"].contains(folder) && failure.error.code == "upstream_timeout"
                let limited = ["rate_limited", "spend_limited"].contains(failure.error.code) || timeoutException
                #expect((failure.error.retryAfterSeconds != nil) == limited, "\(folder)/\(name)")
                let body = try Backend.Coding.decoder.decode(Backend.ErrorBody.self, from: data(folder, name))
                let mapped = Backend.Failure(body)
                #expect(mapped.flowFailure.message == body.message)
                let knownCodes: Set = [
                    "invalid_request", "invalid_credentials", "unauthenticated", "session_revoked", "invite_required", "suspended",
                    "not_found", "idempotency_mismatch", "update_required", "rate_limited", "spend_limited", "upstream_timeout",
                    "upstream_unavailable", "internal", "invite_invalid", "invite_used", "invite_expired",
                ]
                if !knownCodes.contains(body.code) {
                    #expect(mapped.kind == .unknown(code: body.code))
                    #expect(mapped.flowFailure.kind == .unknown)
                }
            }
            if folder == "07" {
                #expect(Set(names) == Set(Self.doorErrorCodes.keys))
            }
        }
        let future = Backend.Failure(Backend.ErrorBody(code: "future_contract_code"))
        #expect(future.kind == .unknown(code: "future_contract_code"))
        #expect(future.flowFailure.kind == .unknown)
    }

    @Test("the decoded contract 02 fixtures carry what the screens read")
    func journalValues() throws {
        let today = try envelope(Today.self, "02", "entries.today")
        #expect(today.entries.map(\.kind) == [.typed, .voice, .imported])
        #expect(today.entries.map(\.reading) == [.read, .reading, .waiting])
        #expect(today.entries.allSatisfy { $0.delivery == .sent })
        #expect(today.entries[0].createdAt < today.entries[1].createdAt, "today is oldest first")

        let v2 = try envelope(LatestBrief.self, "02", "brief.latest.v2")
        #expect(v2.brief?.audio?.durationSeconds == 74.2)
        #expect(v2.brief?.parts.last?.startSeconds == 41.5)
        #expect(try envelope(LatestBrief.self, "02", "brief.latest.off").enabled == false)
        let making = try envelope(LatestBrief.self, "02", "brief.latest.making")
        #expect(making.brief == nil && making.enabled && making.nextAt != nil)
        #expect(try envelope(LatestBrief.self, "02", "brief.latest.none").nextAt == nil)
        #expect(try envelope(Answer.self, "02", "guess.answer.expired").status == .expired)
        let briefs = try envelope(BriefPage.self, "02", "briefs.list").briefs
        #expect(briefs.map(\.date) == ["2026-10-21", "2026-10-20"], "briefs are newest first")
        #expect(briefs[0].createdAt > briefs[1].createdAt)

        let search = try envelope(EntryPage.self, "02", "entries.search")
        let entry = try #require(search.entries.first)
        let match = try #require(entry.matches?.first)
        let utf16 = Array(entry.text.utf16)
        #expect(String(decoding: utf16[match.start ..< match.start + match.length], as: UTF16.self) == "canal", "ranges are UTF-16 code units")
        // A surrogate pair before the match: the UTF-16 offset differs from the scalar offset, so this fails if ranges were scalars.
        let astral = try envelope(EntryPage.self, "02", "entries.search.astral")
        let astralEntry = try #require(astral.entries.first)
        let astralMatch = try #require(astralEntry.matches?.first)
        let astralUTF16 = Array(astralEntry.text.utf16)
        #expect(String(decoding: astralUTF16[astralMatch.start ..< astralMatch.start + astralMatch.length], as: UTF16.self) == "canal")
        #expect(astralMatch.start != Array(astralEntry.text.unicodeScalars).firstIndex(of: "c"), "the scalar offset would be one less")

        let took = try envelope(Journal.Took.self, "02", "took")
        #expect(took.items.map(\.sureness) == [.fairlySure, .verySure, .justAHunch])
        #expect(took.isSettled)
        #expect(try !envelope(Journal.Took.self, "02", "took.waiting").isSettled)

        guard case let .applied(echo, target, retired) = try envelope(Journal.CorrectionOutcome.self, "02", "correction.applied") else {
            Issue.record("applied didn't decode as applied")
            return
        }
        #expect(echo.hasPrefix("got it."))
        #expect(target?.kind == .fact)
        #expect(retired == 3)
        #expect(try envelope(Journal.CorrectionOutcome.self, "02", "correction.not") == .notACorrection)
    }

    @Test("the auth fixtures decode into the session's own types, with their access state and name")
    func authValues() throws {
        let member = try envelope(Backend.AuthResponse.self, "00", "auth.response")
        #expect(member.access.state == .member)
        #expect(member.user.firstName == "sam")
        #expect(!member.user.isNew)
        #expect(member.accessTokenExpiresAt == Date(timeIntervalSince1970: 1_792_570_500))

        let waitlisted = try envelope(Backend.AuthResponse.self, "00", "auth.response.waitlisted")
        #expect(waitlisted.access.state == .waitlisted)
        #expect(waitlisted.user.isNew)

        let first = try JSONDecoder.contract.decode(AppleBody.self, from: data("00", "auth-apple.request"))
        #expect(first.firstAuthorization == .init(givenName: "sam", familyName: nil, email: nil))
        let later = try JSONDecoder.contract.decode(AppleBody.self, from: data("00", "auth-apple.request.minimal"))
        #expect(later.firstAuthorization == nil)
        #expect(try envelope(Backend.SignedOut.self, "00", "signout.response").signedOut)
    }

    @Test("the invite fixtures decode into the session's own types: the stub, the face, the three invites")
    func inviteValues() throws {
        let redeemed = try envelope(Session.Redeemed.self, "00", "redeem.response")
        #expect(redeemed.access.state == .approved)
        #expect(redeemed.invitedBy == "priya")
        #expect(redeemed.invite == Session.Stub(serial: 412, redeemedOn: "2026-10-21"))
        #expect(try envelope(Session.Redeemed.self, "00", "redeem.response.alreadyin").invite == nil)
        #expect(try envelope(Session.AccessInfo.self, "00", "access.waitlisted") == Session.AccessInfo(state: .waitlisted, onWaitlist: true))

        let mine = try envelope(Session.InvitesMine.self, "00", "invites-mine").invites
        #expect(mine.count == 3)
        #expect(mine.map(\.state) == [.used, .unused, .unused])
        #expect(mine[0].link == nil && mine[1].link != nil)

        let usable = try envelope(Session.InviteCheck.self, "01", "invite.check.usable")
        #expect(usable.usable && usable.reason == nil)
        #expect(usable.face == Session.TicketFace(from: "priya", kind: .member, serial: 412, issuedOn: "2026-10-19"))
        let yours = try envelope(Session.InviteCheck.self, "01", "invite.check.yours")
        #expect(!yours.usable && yours.reason == .yours && yours.face != nil)
        let alreadyIn = try envelope(Session.InviteCheck.self, "01", "invite.check.alreadyin")
        #expect(!alreadyIn.usable && alreadyIn.reason == .alreadyIn && alreadyIn.face == nil)
        _ = try JSONDecoder.contract.decode(Backend.InviteCodeBody.self, from: data("01", "invite.check.request"))
        _ = try JSONDecoder.contract.decode(Backend.InviteCodeBody.self, from: data("01", "invite.redeem.request"))
        #expect(try envelope(Session.Redeemed.self, "01", "invite.redeem.response").invite?.serial == 412)
    }

    @Test("contract 06's account deletion: the request is exactly the app's body, the 202 decodes, the 409 maps to a refusal")
    func accountDeletionFixtures() throws {
        let check = Self.request(Backend.AccountDeleteBody.self, required: ["confirm"], optional: ["appleAuthorizationCode"])
        try check(data("06", "account.delete.request"))
        let fixture = try JSONDecoder.contract.decode(Backend.AccountDeleteBody.self, from: data("06", "account.delete.request"))
        #expect(fixture == Backend.AccountDeleteBody(appleAuthorizationCode: "c0de.fake.0000"), "the app sends the same body")

        let accepted = try envelope(Backend.AccountDeletion.self, "06", "account.delete.response")
        #expect(accepted.deletion.state == .deleting)
        #expect(accepted.deletion.id == "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c03")

        let failure = try Backend.Failure(Backend.Coding.decoder.decode(Backend.ErrorBody.self, from: data("06", "error.apple_confirmation_required")))
        #expect(failure.kind == .unknown(code: "apple_confirmation_required"))
        #expect(Session.AccountDeletion.refusal(failure.kind) == .appleConfirmationRequired)
    }

    @Test("an enum value the app doesn't know decodes as unknown, never failing the response")
    func unknownEnumValuesDecode() throws {
        let bytes = Data(#"{"id":"x","kind":"podcast","text":"t","createdAt":"2026-10-21T13:02:11Z","day":"2026-10-21","reading":"skimmed"}"#.utf8)
        let entry = try JSONDecoder.contract.decode(Journal.Entry.self, from: bytes)
        #expect(entry.kind == .unknown)
        #expect(entry.reading == .unknown)
        let outcome = try JSONDecoder.contract.decode(Journal.CorrectionOutcome.self, from: Data(#"{"outcome":"later"}"#.utf8))
        #expect(outcome == .failed(.unknown))
    }

    // MARK: - Helpers

    @Test("contract 06's account subset decodes into the app model; null plans and missing additive fields are nil")
    func accountSummaryFixtures() throws {
        for (name, check) in Self.accountResponses {
            try check(data("06", name))
        }
        let full = try envelope(Backend.Account.self, "06", "account")
        #expect(full.plan != nil)
        for name in ["account.minimal", "account.apple"] {
            #expect(try envelope(Backend.Account.self, "06", name).plan == nil)
        }
        let minimal = try envelope(Backend.Account.self, "06", "account.minimal")
        #expect(minimal.memberSince == nil && minimal.briefEnabled == false)
        #expect(Flows.Account(full).plan == nil, "V0 does not expose the backend plan")
    }

    @Test("unknown account enums survive and optional account fields accept explicit null")
    func accountUnknownValuesAndNulls() throws {
        var object = try #require(JSONSerialization.jsonObject(with: data("06", "account")) as? [String: Any])
        var payload = try #require(object["data"] as? [String: Any])
        var plan = try #require(payload["plan"] as? [String: Any])
        plan["period"] = "future-period"
        plan["store"] = "future-store"
        plan["renewsOrEndsAt"] = NSNull()
        payload["plan"] = plan
        payload["signedInWith"] = "future-provider"
        payload["memberSince"] = NSNull()
        payload["briefEnabled"] = NSNull()
        object["data"] = payload
        let bytes = try JSONSerialization.data(withJSONObject: object)
        let account = try JSONDecoder.contract.decode(Envelope<Backend.Account>.self, from: bytes).data
        #expect(account.signedInWith == .unknown)
        #expect(account.plan?.period == .unknown && account.plan?.store == .unknown)
        #expect(account.plan?.renewsOrEndsAt == nil)
        #expect(account.memberSince == nil && account.briefEnabled == nil)
        plan.removeValue(forKey: "renewsOrEndsAt")
        payload["plan"] = plan
        object["data"] = payload
        let missingDate = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder.contract.decode(Envelope<Backend.Account>.self, from: missingDate).data.plan?.renewsOrEndsAt == nil)
    }

    private func checkFolder(_ folder: String, responses: [String: (Data) throws -> Void], requests: [String: (Data) throws -> Void]) throws {
        let names = try fixtureNames(folder)
        #expect(!names.isEmpty)
        for name in names where !name.hasPrefix("error.") {
            if let check = responses[name] ?? requests[name] {
                do {
                    try check(data(folder, name))
                } catch {
                    Issue.record("\(folder)/\(name): \(error)")
                }
            } else {
                Issue.record("\(folder)/\(name).json has no model: map it in ContractFixtureTests")
            }
        }
        for name in Set(responses.keys).union(requests.keys) where !names.contains(name) {
            Issue.record("\(folder)/\(name).json is mapped but missing")
        }
    }

    private func fixtureNames(_ folder: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: Self.root.appendingPathComponent(folder).path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
    }

    private func data(_ folder: String, _ name: String) throws -> Data {
        try Data(contentsOf: Self.root.appendingPathComponent(folder).appendingPathComponent("\(name).json"))
    }

    private func envelope<Payload: Decodable>(_: Payload.Type, _ folder: String, _ name: String) throws -> Payload {
        let decoded = try JSONDecoder.contract.decode(Envelope<Payload>.self, from: data(folder, name))
        #expect(decoded.success)
        return decoded.data
    }

    private static func decodes<Payload: Decodable>(_: Payload.Type) -> (Data) throws -> Void {
        { bytes in _ = try JSONDecoder.contract.decode(Envelope<Payload>.self, from: bytes) }
    }

    private static func request<Body: Decodable>(_: Body.Type, required: Set<String>, optional: Set<String> = []) -> (Data) throws -> Void {
        { bytes in
            _ = try JSONDecoder.contract.decode(Body.self, from: bytes)
            let object = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            let keys = Set(object.keys)
            #expect(required.isSubset(of: keys), "missing \(required.subtracting(keys))")
            #expect(keys.isSubset(of: required.union(optional)), "unexpected \(keys.subtracting(required.union(optional)))")
        }
    }
}
