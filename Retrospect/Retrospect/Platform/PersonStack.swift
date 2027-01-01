import Foundation
import os
import UIKit

extension Platform {
    /// Everything built for one signed-in person on their store (ATT.3): the outbox, their flags, the journal's
    /// repository and live data, the first run's seam, the media source and the player. `AppEnvironment` opens one
    /// when a person's store opens, closes it when their session ends, and forwards to it meanwhile.
    ///
    /// `open` builds the objects in the order `AppEnvironment.openJournal` did; `close` stops them in the order
    /// `closeStore` did, and waits where it waited (the outbox's send in flight). Erasing the store is not this
    /// class's: the environment does that after `close`, by its kept-store rules.
    ///
    /// Later per-person seams (podcasts, the first episode, entries, the transcript) are each an
    /// `extension PersonStack { … }` in `Platform/PersonStack+<Group>.swift`, registered by one line in `open`
    /// (group files register here), so this file stays the core and one group's PR never touches another's.
    /// A group is a `Group` object the stack keeps and closes, last registered first, after the journal's data
    /// stops and before the outbox does; a group that owns a repository closes it inside its own `close`.
    @MainActor
    final class PersonStack {
        /// The outbox on the person's store, started: what was left unsent goes out.
        let outbox: Store.Outbox
        /// The person's small flags ("you're in" seen, INVITE-FLAGS).
        let personFlags: Store.PersonFlags
        let briefShapes: Store.BriefShapes
        let repository: Platform.Repositories.Journal
        /// The journal's live data (PL3.1a).
        let journalData: LiveJournalData
        let accountData: LiveAccountData
        /// The first run's live seam (FR.b1.data): answers through the outbox.
        let firstRun: LiveFirstRunData
        /// Where the player gets a brief's audio file (PL3.1b).
        let mediaSource: Platform.Media.Source
        /// The one player (PLP.1a): plays today's brief from `mediaSource`.
        let playback: Platform.Media.LivePlayback

        /// A later per-person seam (`PersonStack+<Group>.swift`): built in `open`, closed with the stack.
        protocol Group: AnyObject {
            func close() async
        }

        /// The registered groups (an extension can't hold a stored property), in registration order.
        private var groups: [any Group] = []

        func register(_ group: any Group) {
            groups.append(group)
        }

        /// The registered group of type `G`; a group asked for before it was registered is a programmer error.
        func group<G: Group>(_: G.Type) -> G {
            for candidate in groups {
                if let found = candidate as? G {
                    return found
                }
            }
            preconditionFailure("\(G.self) was not registered in PersonStack.open")
        }

        private init(
            accountData: LiveAccountData,
            outbox: Store.Outbox, personFlags: Store.PersonFlags, briefShapes: Store.BriefShapes, repository: Platform.Repositories.Journal,
            journalData: LiveJournalData, firstRun: LiveFirstRunData, mediaSource: Platform.Media.Source,
            playback: Platform.Media.LivePlayback
        ) {
            self.outbox = outbox
            self.personFlags = personFlags
            self.briefShapes = briefShapes
            self.repository = repository
            self.journalData = journalData
            self.accountData = accountData
            self.firstRun = firstRun
            self.mediaSource = mediaSource
            self.playback = playback
        }

        /// What the app lends every person's stack: the one client for the `/v2` doors, the one session, the
        /// connection and the log. Nothing in it is the person's.
        struct Dependencies {
            let client: Backend.Client
            let session: Session.Manager
            let reachability: any Backend.Reachability
            let log: any Platform.LogSink
        }

        /// Whether the reflect door takes the `voice` field. A server from before F371 refuses it; that is remembered
        /// for the session, so each reflection is asked (and counted against the limit) once, not twice.
        final class ReflectVoiceField: Sendable {
            private let refused = OSAllocatedUnfairLock(initialState: false)

            var isRefused: Bool {
                refused.withLock { $0 }
            }

            func refuse() {
                refused.withLock { $0 = true }
            }
        }

        /// F371: the reflection and its audio in one round trip; the audio is handed to the voice so the line starts
        /// the moment it is said. Not under VoiceOver (nobody would hear it), and not once the server has refused
        /// the field: then the words alone are asked for, and the voice fetches its own audio.
        static func reflection(
            _ question: String, _ answer: String, client: any Backend.Sending, voice: Platform.Speech.ServerVoice, field: ReflectVoiceField
        ) async -> String? {
            typealias Door = Backend.Endpoints.OnboardingReflect
            let wantsVoice = await MainActor.run { !UIAccessibility.isVoiceOverRunning } && !field.isRefused
            guard wantsVoice else {
                return try? await client.send(Door(question: question, answer: answer)).reflection
            }
            do {
                let both = try await client.send(Door(question: question, answer: answer, voice: true))
                if let clip = both.clip {
                    await voice.hold(clip, for: both.reflection)
                }
                return both.reflection
            } catch let failure as Backend.Failure where failure.kind == .invalidRequest {
                // only the older server's refusal of the field is worth a second ask; a slow or failed one is not
                field.refuse()
                return try? await client.send(Door(question: question, answer: answer)).reflection
            } catch {
                return nil
            }
        }

        /// The per-person stack on their store: the outbox (started, so what was left unsent goes out), the
        /// journal's live data on it, the first run (opened), the media source and the player.
        /// `sender` is the tests' seam for the outbox; the app sends through the client. `nowPlaying` is the tests' seam for
        /// the lock screen; the app tells the system. `purchasing` is Apple's store (the app's; nil in previews and tests,
        /// where nothing is sold).
        static func open(
            database: Store.LocalDatabase,
            userID: String,
            using app: Dependencies,
            sender: (any Store.OutboxSending)? = nil,
            nowPlaying: (any Platform.Media.NowPlayingSink)? = nil,
            purchasing: (any Platform.Billing.Purchasing)? = nil
        ) -> PersonStack {
            let (client, session, reachability, log) = (app.client, app.session, app.reachability, app.log)
            // 24b: the outbox sends entries to the threads door and notes where they landed; the journal reads it
            let ledger = Store.ThreadLedger()
            let outbox = Store.Outbox(
                database: database, sender: sender ?? Store.ClientSender(client: client, threads: ledger), reachability: reachability, log: log
            )
            let personFlags = Store.PersonFlags(database: database)
            let briefShapes = Store.BriefShapes(database: database)
            let repository = Platform.Repositories.Journal(database: database, client: client)
            // PW.everyone: one gate for the person; the journal's two reply doors say when a reply needed a plan
            let planGate = Flows.PlanGate()
            let journalData = LiveJournalData(
                repository: repository, outbox: outbox, reachability: reachability, conversation: client,
                threads: LiveThreads(client: client, ledger: ledger)
            )
            planGate.follow(journalData)
            let ear = LiveListening(recognizer: Platform.Speech.Recognizer(conversation: true))
            let voice = Platform.Speech.ServerVoice.live(client: client)
            let voiceField = ReflectVoiceField()
            let firstRun = LiveFirstRunData(
                outbox: outbox, session: session, userID: userID, listening: ear, voice: voice,
                reflect: { question, answer in await Self.reflection(question, answer, client: client, voice: voice, field: voiceField) }
            )
            Task { await firstRun.open() }
            let source = Platform.Media.Source(
                isOnline: { await reachability.isOnline },
                refetch: { try await repository.refreshBrief().brief }
            )
            // the podcasts group is built before the player, so an episode item resolves through its data
            let podcasts = Podcasts.open(client: client)
            let podcastsData: any Flows.PodcastsData = podcasts.data
            let playback = Platform.Media.LivePlayback(
                engine: Platform.Media.AVPlayerEngine(), session: Platform.Media.SystemAudioSession(),
                resolve: { item, rate in
                    try await Self.audioFile(for: item, rate: rate, repository: repository, source: source, podcasts: podcastsData)
                },
                log: log, nowPlaying: nowPlaying ?? Platform.Media.SystemNowPlaying()
            )
            Task { await outbox.start() }
            let stack = PersonStack(
                accountData: LiveAccountData(repository: Platform.Repositories.Account(client: client)),
                outbox: outbox, personFlags: personFlags, briefShapes: briefShapes, repository: repository, journalData: journalData,
                firstRun: firstRun, mediaSource: source, playback: playback
            )
            stack.register(podcasts)
            stack.register(You.open(client: client, outbox: outbox))
            stack.register(Goals.open(client: client))
            stack.register(Connect.open(client: client, reachability: reachability, outbox: outbox))
            stack.register(Purchases.open(client: client, userID: userID, purchasing: purchasing, planGate: planGate))
            return stack
        }

        /// Stops everything that reads or writes the person's store, in order, and waits for it: the journal's
        /// loads, the outbox's send in flight, late writes. The store itself is left to the environment.
        func close() async {
            await personFlags.close() // first: a late "begin" can't land in a store being erased or kept
            await briefShapes.close()
            firstRun.stop()
            journalData.stop()
            await accountData.stop()
            for group in groups.reversed() {
                await group.close()
            }
            await repository.close()
            await outbox.stop()
            playback.unload()
            await mediaSource.erase()
        }

        /// The file the player plays for a brief: the day's brief as the store has it (or the server's, when the
        /// store has another), through the media source's download rules. An episode plays through the person's
        /// podcasts data (its signed link, by id); without `podcasts` only briefs play.
        nonisolated static func audioFile(
            for item: Flows.PlaybackItem, rate: Double, repository: Platform.Repositories.Journal, source: Platform.Media.Source,
            podcasts: (any Flows.PodcastsData)? = nil
        ) async throws -> URL {
            if item.kind == .episode, let podcasts {
                return try await episodeFile(for: item, rate: rate, podcasts: podcasts, source: source)
            }
            guard item.kind == .brief else { throw Platform.Media.Source.Failure.unavailable(.notPlayable) }
            var brief = await repository.cachedBrief()?.brief
            if brief?.id != item.id {
                do {
                    brief = try await repository.refreshBrief().brief
                } catch let failure as Backend.Failure where failure.kind == .offline {
                    // no connection and not the brief on the phone: say offline (a tap later retries), not "can't play"
                    throw Platform.Media.Source.Failure.offline
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw Platform.Media.Source.Failure.unavailable(.notFetched)
                }
            }
            guard let brief, brief.id == item.id else { throw Platform.Media.Source.Failure.unavailable(.notPlayable) }
            return try await source.playableFile(for: brief, rate: rate)
        }

        /// The download from the link the item was handed; a failure comes back as a value so the caller can decide
        /// whether one fresh look at the episode is worth it. Cancellation still throws.
        nonisolated private static func handedFile(
            for item: Flows.PlaybackItem, audio: Backend.Podcasts.Audio, rate: Double, source: Platform.Media.Source,
            renew: @Sendable () async throws -> Backend.Podcasts.Audio?
        ) async throws -> Result<URL, Platform.Media.Source.Failure> {
            do {
                return try await .success(source.playableFile(
                    id: item.id, audio: audio, durationSeconds: item.durationSeconds ?? audio.durationSeconds ?? 0, rate: rate, refetch: renew
                ))
            } catch let failure as Platform.Media.Source.Failure {
                return .failure(failure)
            }
        }

        /// An episode's file, kept under the episode's id. The item carries the link of the episode the sheet just
        /// fetched (P.load-audio): the download starts from it and the episode is not asked for a second time.
        /// Only when that link fails to give a file (it ran out, storage refused it), or the item has none (a failed
        /// open, a retry), is the episode asked for. No audio is unavailable with its reason (a server
        /// that didn't answer included), no connection is offline, and signed-out ends the load quietly.
        nonisolated private static func episodeFile(
            for item: Flows.PlaybackItem, rate: Double, podcasts: any Flows.PodcastsData, source: Platform.Media.Source
        ) async throws -> URL {
            var handedTrouble: Platform.Media.Trouble?
            if let handed = item.audio {
                switch try await handedFile(for: item, audio: handed, rate: rate, source: source, renew: renewal(of: item.id, from: podcasts)) {
                case let .success(file): return file
                case let .failure(failure):
                    // a new link was already asked for and not had (asking again would be the same request); offline
                    // and sign-out are answers, not reasons to look again
                    guard case let .unavailable(reason) = failure, reason != .linkNotRenewed else { throw failure }
                    // the handed link gave no file: one fresh look at the episode before giving up
                    handedTrouble = reason
                }
            }
            return try await freshFile(for: item, rate: rate, podcasts: podcasts, source: source, after: handedTrouble)
        }

        /// The episode asked for now, and its file. `after` is why the handed link gave nothing, when that is what led
        /// here: if this look fails too, that reason is the one worth keeping.
        nonisolated private static func freshFile(
            for item: Flows.PlaybackItem, rate: Double, podcasts: any Flows.PodcastsData, source: Platform.Media.Source,
            after handedTrouble: Platform.Media.Trouble?
        ) async throws -> URL {
            let episode: Backend.Podcasts.Episode
            switch await podcasts.episode(id: item.id) {
            case let .success(found): episode = found
            case let .failure(failure):
                // a downloaded episode plays without a current signed link (offline, or a saved answer whose link ran out)
                if failure.kind != .signedOut, let kept = await source.keptFile(id: item.id) {
                    return kept
                }
                if failure.kind == .signedOut { throw CancellationError() }
                if failure.isOffline { throw Platform.Media.Source.Failure.offline }
                throw Platform.Media.Source.Failure.unavailable(handedTrouble ?? .notFetched)
            }
            guard let audio = episode.audio else { throw Platform.Media.Source.Failure.unavailable(.noAudioLink) }
            return try await source.playableFile(
                id: item.id, audio: audio, durationSeconds: episode.durationSeconds, rate: rate, refetch: renewal(of: item.id, from: podcasts)
            )
        }

        /// A new signed link for the episode, for when the one in hand would run out before the audio has played.
        nonisolated private static func renewal(
            of id: String, from podcasts: any Flows.PodcastsData
        ) -> @Sendable () async throws -> Backend.Podcasts.Audio? {
            {
                if case let .success(again) = await podcasts.episode(id: id) {
                    again.audio
                } else {
                    nil
                }
            }
        }
    }
}
