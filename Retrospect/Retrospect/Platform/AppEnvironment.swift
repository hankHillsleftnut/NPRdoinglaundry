import Foundation
import Observation
import SwiftUI
import UIKit

extension Platform {
    /// Everything new code depends on, built once at launch and handed down
    /// with `.environment(_:)`. Nothing new is a singleton: tests and previews
    /// build their own with `preview()`.
    ///
    /// Each later byte adds its dependency here as a protocol-typed member
    /// (the session, client, store, outbox, router, billing and flows), so
    /// tests can swap in fakes.
    ///
    /// Views read it with `@Environment(Platform.AppEnvironment.self)`. It's
    /// named `AppEnvironment`, not `Environment`, so code inside `extension
    /// Platform` can still use SwiftUI's `@Environment` wrapper.
    @MainActor @Observable
    final class AppEnvironment {
        /// How this launch runs: sample or live data, which server, the screen
        /// launcher's page and state.
        let launch: Platform.LaunchOptions
        /// Which server, and the version every request reports.
        let configuration: Backend.Configuration
        let log: any Platform.LogSink
        /// The one session (PL1.5): reads, renews and ends it; the client's token provider.
        let session: Session.Manager
        /// The one client for the `/v2` doors.
        let client: Backend.Client
        let reachability: any Backend.Reachability
        /// The invite: a pending code, its check after sign-in, the tear (PL1.7).
        let invites: Session.InviteCenter
        /// Whether a code waits for after sign-in (APP-ROOT): the root shows the invite gate for it.
        let pendingInvite: Platform.PendingInvite
        /// The version floor (PL1.6): whether this build must update.
        let floor: Platform.VersionFloor
        /// Every way into the app: links, universal links (PL5.2). An invite goes straight to `invites`.
        let router: Routing.Router
        /// What the app did, for "send a report" (DG.3). No database until
        /// the store opens after sign-in (`attach`); until then it keeps the
        /// newest records in memory.
        let diagnostics: Platform.Diagnostics.Recorder
        let usage: Platform.Diagnostics.UsageSender // sends the recorder's events in batches (`AppEnvironment+Usage.swift`)
        private let crashReporter: Platform.Diagnostics.CrashReporter
        private let backgroundTasks: Platform.BackgroundTasks
        private let openDatabase: @Sendable (String) throws -> Store.LocalDatabase
        /// The tests' seam for the person's outbox (`PersonStack.open(sender:)`); nil in the app, which sends through the client.
        private let outboxSender: (any Store.OutboxSending)?
        /// Diagnostics work runs one piece after another on this chain, so
        /// foreground and background land in the order the scene changed.
        private var diagnosticsWork: Task<Void, Never>?
        private var sessionFollow: Task<Void, Never>?
        private var stateFollow: Task<Void, Never>?

        /// Where the new session stands, as last seen; nil before the first answer. The new root shows the
        /// sign-in screen or the app from this, never from the old client.
        private(set) var sessionState: Session.State?
        /// True when the signed-in person's store could not be opened; the root offers "try again" (`retryOpeningStore`).
        private(set) var storeOpenFailed = false
        /// The sign-in coordinator: Apple and, when configured, Google. It is the only
        /// thing that gives `Session.Manager` a credential.
        let signIn: Session.SignInCoordinator

        /// Everything built for the signed-in person on their store (ATT.3); nil while signed out. Opened with
        /// the store and closed before it is erased or kept, so the next person never sees the last one's.
        private(set) var person: PersonStack?
        /// The outbox, readable from the session manager's sign-out check (the manager is built first).
        private let unsentSource: Box<Store.Outbox?>
        /// Whose store the per-person stack is open on; nil when none is. Asking again for that person does nothing.
        private var openUserID: String?
        /// Whose rows were left on the phone when their session ended on its own; erased the moment a different person signs in.
        private var keptUserID: String?

        // The person's objects, as the screens read them (nil while signed out). Each is the stack's own:
        // `person` is observed, so a view reading one follows the stack opening and closing.

        /// The outbox, once the person's store is open (sign-in, PL1.5 / PL2.3). The scene-phase and background-task bridges drain it.
        var outbox: Store.Outbox? {
            person?.outbox
        }

        /// The signed-in person's journal data (PL3.1a).
        var journalData: LiveJournalData? {
            person?.journalData
        }

        /// Where the player gets a brief's audio file (PL3.1b).
        var mediaSource: Platform.Media.Source? {
            person?.mediaSource
        }

        /// The one player (PLP.1a): plays today's brief from `mediaSource`.
        var playback: Platform.Media.LivePlayback? {
            person?.playback
        }

        /// The person's small flags ("you're in" seen, INVITE-FLAGS).
        var personFlags: Store.PersonFlags? {
            person?.personFlags
        }

        /// The first run's live seam (FR.b1.data): answers through the outbox.
        var firstRun: LiveFirstRunData? {
            person?.firstRun
        }

        /// True once the backend has said this version is too old (PL1.6); never false again.
        var updateRequired: Bool {
            floor.updateRequired
        }

        init(
            launch: Platform.LaunchOptions = .standard,
            configuration: Backend.Configuration,
            log: any Platform.LogSink,
            session: Session.Manager,
            client: Backend.Client,
            reachability: any Backend.Reachability,
            invites: Session.InviteCenter,
            floor: Platform.VersionFloor,
            backgroundTasks: Platform.BackgroundTasks = .uiKit,
            openDatabase: @escaping @Sendable (String) throws -> Store.LocalDatabase = { try Store.LocalDatabase.inMemory(ownerUserID: $0) },
            unsentSource: Box<Store.Outbox?> = Box(nil),
            outboxSender: (any Store.OutboxSending)? = nil,
            firstAuthorization: any Session.FirstAuthorizationKeeping = Session.MemoryFirstAuthorization(),
            pendingInviteCode: @escaping @Sendable () async -> String? = { nil },
            diagnostics: Platform.Diagnostics.Recorder? = nil, usageSharing: Bool = false,
            serverWake: Session.ServerWake? = nil
        ) {
            self.unsentSource = unsentSource
            self.launch = launch
            self.configuration = configuration
            self.log = log
            self.session = session
            self.client = client
            self.reachability = reachability
            self.invites = invites
            self.floor = floor
            let pendingInvite = Platform.PendingInvite(read: pendingInviteCode)
            self.pendingInvite = pendingInvite
            router = Routing.Router(inviteBase: configuration.inviteBase, log: log, receiveInvite: {
                await invites.received(code: $0)
                await pendingInvite.refresh() // a link that arrives signed out moves the root to the gate
            })
            let google = Session.GoogleConfiguration.read().map {
                Session.GoogleSignIn(
                    client: client,
                    installer: session,
                    authorization: Session.SystemGoogleAuthorization(configuration: $0),
                    log: log,
                    wake: serverWake
                )
            }
            signIn = Session.SignInCoordinator(
                apple: Session.AppleSignIn(client: client, installer: session, log: log, keeper: firstAuthorization, wake: serverWake),
                log: log, google: google, taps: diagnostics
            )
            self.backgroundTasks = backgroundTasks
            self.openDatabase = openDatabase
            self.outboxSender = outboxSender
            // The client's recorder when the caller built one (`live`, `preview`), so requests and the rest share one.
            self.diagnostics = diagnostics ?? Platform.Diagnostics.Recorder(log: log, keepsUnsent: usageSharing)
            usage = .live(recorder: self.diagnostics, client: client, session: session, reachability: reachability, sharing: usageSharing)
            crashReporter = Platform.Diagnostics.CrashReporter(sink: self.diagnostics)
        }

        /// The app's environment, set by this launch's options (always live
        /// production in a release build), logging to the system log. Options
        /// that were ignored are logged by flag, never by value. Builds the
        /// session and the client, joins them, and sets the old app's bridges.
        static func live(
            launch: Platform.LaunchOptions = .current,
            log: any Platform.LogSink = Log.SystemSink(),
            reachability: any Backend.Reachability = Backend.PathReachability()
        ) -> AppEnvironment {
            launch.problems.forEach { log.record(.launchOptionIgnored($0)) }
            let configuration = Backend.Configuration.resolve(launch.environment)
            if launch.environment == .staging, configuration.environment == .local {
                log.record(.stagingResolvedToLocal)
            }
            let store = Session.Store()
            let unsentSource = Box<Store.Outbox?>(nil)
            let session = Session.Manager(
                store: store,
                mirror: Session.LegacyMirror(
                    keychain: Session.SystemKeychain(service: Session.Store.legacyService),
                    stateChanged: { Bridges.legacyStateChanged(userID: $0) }
                ),
                log: log,
                launchCheck: Launch.installCheck.value,
                probeUnlock: { Session.SystemKeychain(service: Session.Store.service).probeUnlock() },
                clearGate: { Bridges.clearSignInGate() },
                appleCredentialState: Session.AppleRevocationCheck.live,
                unsentCount: { await Self.unsentCount(in: unsentSource) }
            )
            let floor = VersionFloor(runningVersion: configuration.appVersion, log: log)
            // Built before the client, so every request lands in the one recorder sign-in attaches (DG.4.live).
            let diagnostics = Platform.Diagnostics.Recorder(log: log, keepsUnsent: Platform.Diagnostics.UsagePreference.isOn())
            let client = Backend.Client(
                configuration: configuration, tokens: session, reachability: reachability, log: log,
                diagnostics: diagnostics,
                onUpdateRequired: { Task { @MainActor in floor.serverRequiresUpdate() } }
            )
            session.connect(client)
            Bridges.refreshLegacy = { await session.refreshForLegacy() }
            Bridges.legacySignedOut = { _ = await session.signOut(force: true) }
            let invites = Session.InviteCenter(store: store, client: client, session: session, log: log)
            invites.start()
            return AppEnvironment(
                launch: launch, configuration: configuration, log: log, session: session, client: client, reachability: reachability,
                invites: invites, floor: floor,
                openDatabase: { try Store.LocalDatabase.onDisk(ownerUserID: $0) },
                unsentSource: unsentSource,
                firstAuthorization: store,
                pendingInviteCode: { try? await store.pendingInviteCode() },
                diagnostics: diagnostics, usageSharing: Platform.Diagnostics.UsagePreference.isOn(), // "help improve retro", as last set
                // B.signin-retry: the sign-in doors wake the server as their sheet opens (live only: previews and tests send nothing)
                serverWake: Session.ServerWake(ping: Backend.HealthPing.live(baseURL: configuration.baseURL), log: log)
            )
        }

        /// For previews and tests: no network, no disk, no Keychain; logs are
        /// kept in memory. The session starts signed out and nothing it does
        /// reaches the old app.
        static func preview(
            makeClient: (@Sendable (
                Backend.Configuration, any Backend.TokenProviding, any Backend.Reachability, any Platform.LogSink,
                (any Platform.Diagnostics.Sink)?, @escaping @Sendable () -> Void
            ) -> Backend.Client)? = nil,
            log: any Platform.LogSink = Log.Recorder(),
            backgroundTasks: Platform.BackgroundTasks = .uiKit,
            openDatabase: @escaping @Sendable (String) throws -> Store.LocalDatabase = { try Store.LocalDatabase.inMemory(ownerUserID: $0) },
            outboxSender: (any Store.OutboxSending)? = nil
        ) -> AppEnvironment {
            let configuration = Backend.Configuration.resolve(.local, info: [:])
            let store = Session.Store(keychain: Session.MemoryKeychain(), legacyKeychain: Session.MemoryKeychain(), defaults: UserDefaults())
            let unsentSource = Box<Store.Outbox?>(nil)
            let session = Session.Manager(
                store: store,
                mirror: Session.LegacyMirror(keychain: Session.MemoryKeychain(), stateChanged: { _ in }),
                log: log,
                launchCheck: .alreadyDone,
                probeUnlock: { .unlocked },
                clearGate: {},
                appleCredentialState: { _ in .unknown },
                unsentCount: { await Self.unsentCount(in: unsentSource) }
            )
            let reachability = Backend.PathReachability(monitor: nil)
            let floor = VersionFloor(runningVersion: configuration.appVersion, log: log)
            let diagnostics = Platform.Diagnostics.Recorder(log: log)
            let client = makeClient?(
                configuration, session, reachability, log, diagnostics, { Task { @MainActor in floor.serverRequiresUpdate() } }
            ) ?? Backend.Client(
                configuration: configuration, tokens: session, reachability: reachability, log: log,
                diagnostics: diagnostics,
                onUpdateRequired: { Task { @MainActor in floor.serverRequiresUpdate() } }
            )
            session.connect(client)
            let invites = Session.InviteCenter(store: store, client: client, session: session, log: log)
            return AppEnvironment(
                configuration: configuration, log: log, session: session, client: client, reachability: reachability,
                invites: invites, floor: floor, backgroundTasks: backgroundTasks, openDatabase: openDatabase,
                unsentSource: unsentSource, outboxSender: outboxSender,
                pendingInviteCode: { try? await store.pendingInviteCode() },
                diagnostics: diagnostics
            )
        }

        /// Follows the new session's states into `sessionState`, once. It changes nothing else: no store is
        /// opened or erased from here.
        func followSessionState() {
            followSessionState(session.states())
        }

        func followSessionState(_ states: AsyncStream<Session.State>) {
            guard stateFollow == nil else { return }
            stateFollow = Task { [weak self] in
                for await state in states {
                    guard let self else { return }
                    sessionState = state
                }
            }
        }

        /// The scene became active: the session finishes a deferred launch
        /// check, reads, checks Apple, saves what it couldn't, and renews.
        func becameActive() {
            // The version check is its own task: renewal and the invite retry must not
            // wait on its round trip, or on its retries over a bad connection.
            Task { await floor.checkIfDue(using: client) }
            Task {
                await session.becameActive()
                await invites.retryIfWaiting()
            }
        }

        /// Starts following the new session, once, at launch. The per-person stack comes from its states and from
        /// nothing else: Apple sign-in, a renewal, a session the server ended, an Apple revocation and sign-out
        /// are the same stream. The old client's callbacks no longer open or close anything.
        func startSession() {
            follow(session.states())
            Task { await resumeAccountDeletionIfPending() } // a deletion sent before the app died is finished (PL3.7g.min)
        }

        /// `startSession` on any stream of states (tests feed their own); only the first call counts.
        ///   signed in  -> the person's store and stack open (a renewal asks again: nothing changes);
        ///   signed out -> the stack stops, the store STAYS on the phone: whatever the reason, because the stream
        ///                 cannot tell an Apple revocation from a Log Out. Only `logOut` and a different person erase;
        ///   locked     -> nothing.
        func follow(_ states: AsyncStream<Session.State>) {
            guard sessionFollow == nil else { return }
            sessionFollow = Task { [weak self] in
                for await state in states {
                    guard let self else { return }
                    switch state {
                    case let .signedIn(userID, _):
                        await sessionDidChange(to: userID).value
                    case .signedOut:
                        if storeOpenFailed, openUserID == nil {
                            // Signed in with no store: their rows wait in memory; they leave with them, never landing for
                            // the next person (DG.4.live).
                            await enqueueDiagnostics { [diagnostics] in await diagnostics.detach() }.value
                        }
                        storeOpenFailed = false
                        if openUserID != nil {
                            await closeStoreKeeping().value
                        }
                    case .locked:
                        continue
                    }
                }
            }
        }

        private func closeStoreKeeping() -> Task<Void, Never> {
            enqueueDiagnostics { [self] in await closeStore(erasing: false) }
        }

        enum LogOutResult: Equatable {
            case signedOut
            /// Entries are not sent yet and the person has not confirmed: nothing changed.
            case hasUnsent(Int)
        }

        /// The person chose Log Out. With entries not yet sent and no confirmation nothing happens; otherwise the
        /// session ends and the store is erased. The session ends first: if the app dies between, the phone is
        /// signed out with the store kept, which is the safe direction.
        func logOut(confirmed: Bool) async -> LogOutResult {
            let count = await unsentEntryCount()
            if count > 0, !confirmed {
                return .hasUnsent(count)
            }
            _ = await session.signOut(force: true)
            await sessionWillChange().value
            return .signedOut
        }

        @discardableResult
        func sessionWillChange() -> Task<Void, Never> {
            // At once, not behind the queue: nothing the last person held may be taken by the next.
            router.clear()
            return enqueueDiagnostics { [self] in await closeStore(erasing: true) }
        }

        @discardableResult
        func sessionDidChange(to userID: String) -> Task<Void, Never> {
            enqueueDiagnostics { [self] in await openStore(for: userID) }
        }

        /// Stops everything that reads or writes the person's store, in order, and waits for it: the journal's
        /// loads, the outbox's send in flight, late writes. Then, with `erasing`, the store is erased too
        /// (sign-out, another person signing in); without it the rows stay on the phone for the same person's
        /// next sign-in (the server ended the session on its own).
        func closeStore(erasing: Bool) async {
            router.clear() // a destination can name one person's entry: it never waits for the next
            storeOpenFailed = false
            let closing = openUserID
            let leftOver = keptUserID
            keptUserID = erasing ? nil : closing ?? keptUserID
            openUserID = nil
            // The player is silenced before the drop: once `person` is nil the mini players can't reach it, and the
            // stack's close waits for the outbox's send in flight before it unloads, so the last person's brief could
            // sound with nothing to pause it. Then dropped before the rest stops: from here nothing of theirs is
            // reachable through the environment; the stack stops its objects in order and waits before the store goes.
            let person = person
            person?.playback.unload()
            self.person = nil
            await person?.close()
            unsentSource.value = nil
            await diagnostics.detach(erasingDatabase: erasing)
            if erasing, closing == nil, let kept = leftOver {
                await eraseStore(of: kept) // Log Out after the stack already stopped: the kept words go now
            }
        }

        /// Deleting the account (PL3.7g.min): the per-person stack stops and is erased, behind the queue like every close.
        func eraseForDeletion() async {
            router.clear()
            await enqueueDiagnostics { [self] in await closeStore(erasing: true) }.value
        }

        private func eraseStore(of userID: String) async {
            let open = openDatabase
            _ = await Task.detached { try? open(userID).erase() }.value
        }

        /// Opens the person's store and the stack on it. Asking again for the person whose store is open does nothing;
        /// asking for someone else closes and erases the first person's first.
        func openStore(for userID: String) async {
            if openUserID == userID {
                return
            }
            if openUserID != nil {
                await closeStore(erasing: true)
            }
            if let kept = keptUserID, kept != userID {
                // another person on this phone: the last person's unsent words go before anything of the new person's opens
                await eraseStore(of: kept)
                keptUserID = nil
            }
            // The failure flag stays up while a retry runs (the root keeps its retry page, not the journal on nil data);
            // only a store that opened clears it.
            do {
                let open = openDatabase
                let database = try await Task.detached { try open(userID) }.value
                await diagnostics.attach(database)
                openJournal(on: database, for: userID)
                openUserID = userID
                keptUserID = nil
                storeOpenFailed = false
            } catch {
                log.record(.diagnosticsWriteFailed)
                storeOpenFailed = true
            }
        }

        /// "Try again" after the store could not be opened: asks for the signed-in person's store again.
        @discardableResult
        func retryOpeningStore() -> Task<Void, Never>? {
            guard case let .signedIn(userID, _)? = sessionState else { return nil }
            return sessionDidChange(to: userID)
        }

        /// "Try again" for a store that is open but can't be read: closes it keeping the rows (same person), then opens it
        /// again. A store that failed to open is asked for again, as `retryOpeningStore` does.
        @discardableResult
        func reopenStore() -> Task<Void, Never>? {
            guard openUserID != nil else { return retryOpeningStore() }
            // The person is read when the operation runs, not when it was queued: a switch queued ahead of this
            // (A to B) must not have the reopen put A's store back.
            return enqueueDiagnostics { [self] in
                guard let userID = openUserID else { return }
                await closeStore(erasing: false)
                await openStore(for: userID)
            }
        }

        /// Entries not yet sent, for the sign-out question (0 when no store is open).
        func unsentEntryCount() async -> Int {
            await Self.unsentCount(in: unsentSource)
        }

        /// What the sign-out check counts: entries in the open outbox. A store that can't be read counts as one,
        /// so a sign-out never silently discards.
        nonisolated static func unsentCount(in source: Box<Store.Outbox?>) async -> Int {
            guard let outbox = source.value else { return 0 }
            return await (try? outbox.unsentCount()) ?? 1
        }

        /// The per-person stack on their store (`PersonStack.open`), and its outbox where the sign-out check reads it.
        private func openJournal(on database: Store.LocalDatabase, for userID: String) {
            let person = PersonStack.open(
                database: database, userID: userID,
                using: PersonStack.Dependencies(client: client, session: session, reachability: reachability, log: log, diagnostics: diagnostics),
                sender: outboxSender
            )
            self.person = person
            unsentSource.value = person.outbox
        }

        /// Once, when the app's first scene is up: records the launch and
        /// starts listening for crash and hang diagnostics. Not called by the
        /// test host or previews, so neither subscribes to MetricKit.
        func didLaunch() {
            crashReporter.start()
            enqueueDiagnostics { [diagnostics] in
                await diagnostics.record(.event(.appLaunch))
            }
        }

        /// Records foreground and background, and lands what's waiting when the
        /// app goes to the background (it may not come back). The flush runs
        /// under a background task, so the app isn't suspended in the middle
        /// of writing the very records a report is meant to carry.
        @discardableResult
        func scenePhaseChanged(to phase: ScenePhase) -> Task<Void, Never>? {
            switch phase {
            case .active:
                return enqueueDiagnostics { [diagnostics, person] in
                    await diagnostics.record(.event(.appForeground))
                    await person?.group(PersonStack.Connect.self).syncHealthIfDue()
                }
            case .background:
                let keepAwake = backgroundTasks.begin("com.shauryanarang.Retrospect.diagnostics.flush")
                return enqueueDiagnostics { [diagnostics, usage, backgroundTasks] in
                    await diagnostics.record(.event(.appBackground))
                    await diagnostics.flush()
                    keepAwake.end()
                    await usage.sendAsTheAppLeaves(keptAwakeBy: backgroundTasks)
                }
            case .inactive:
                return nil
            @unknown default:
                return nil
            }
        }

        /// Waits for every piece of diagnostics work queued so far. For tests.
        func lifecycleSettled() async {
            await diagnosticsWork?.value
        }

        /// Each callback waits for the previous callback's entire operation,
        /// including its actor calls. The returned task is also a completion point.
        @discardableResult
        private func enqueueDiagnostics(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
            let previous = diagnosticsWork
            let task = Task {
                await previous?.value
                await operation()
            }
            diagnosticsWork = task
            return task
        }
    }

    /// Keeps the app running a little longer for work that must finish
    /// (`UIApplication.beginBackgroundTask`). `uiKit` is the real thing; tests
    /// pass closures of their own.
    struct BackgroundTasks: Sendable {
        /// One task kept awake; `end` is safe to call more than once, and the
        /// expiration handler calls it too.
        final class Handle: Sendable {
            private let finish: @Sendable () -> Void
            private let once = OnceFlag()

            init(finish: @escaping @Sendable () -> Void) {
                self.finish = finish
            }

            func end() {
                guard once.claim() else { return }
                finish()
            }
        }

        let begin: @MainActor @Sendable (_ name: String) -> Handle

        @MainActor static let uiKit = BackgroundTasks { name in
            let application = UIApplication.shared
            let box = IdentifierBox()
            let handle = Handle {
                let id = box.take()
                guard id != .invalid else { return }
                Task { @MainActor in application.endBackgroundTask(id) }
            }
            box.set(application.beginBackgroundTask(withName: name) { handle.end() })
            return handle
        }

        private final class IdentifierBox: @unchecked Sendable {
            private let lock = NSLock()
            private var id = UIBackgroundTaskIdentifier.invalid

            func set(_ value: UIBackgroundTaskIdentifier) {
                lock.withLock { id = value }
            }

            /// The id, once; `.invalid` afterwards.
            func take() -> UIBackgroundTaskIdentifier {
                lock.withLock {
                    defer { id = .invalid }
                    return id
                }
            }
        }

        private final class OnceFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var claimed = false

            func claim() -> Bool {
                lock.withLock {
                    defer { claimed = true }
                    return !claimed
                }
            }
        }
    }
}
