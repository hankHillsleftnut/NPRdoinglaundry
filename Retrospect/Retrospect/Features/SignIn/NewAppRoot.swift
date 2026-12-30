//
//  NewAppRoot.swift
//  PL1.4b / PL5.2 / APP-ROOT: the app's root on the new backend, and in a release build the only root. What
//  shows comes from the new session's state and nothing else: a blank page while it is still being read, the
//  invite gate (PI1/PI2) for a new signed-out phone (change 39: the code comes first), for a person who is not
//  let in yet, or who has a code waiting; the sign-in screen (PI0) for a phone that has signed in before, or
//  through one of the gate's doors ("already a member? sign in", the waitlist); a plain "paused" page, and the journal (JR-1) on their live data for a
//  person who is. If the signed-in person's store can't be opened it says so and offers a retry.
//
//  PX.root: once the version floor says this build is too old (`platform.updateRequired`), the force-update
//  page (PX) replaces whatever was showing, signed in or not. Nothing is erased or signed out: the store and
//  the paused outbox stay as they are, so queued words send from the updated build (decision 3).
//
//  FR.b1.root (founder go 28 Oct): the first run (ON-3–9) sits between "begin" and the journal, routed on the
//  person's flags (`PersonFlags.FirstRun`): "begin" starts it, leaving it marks it done. An existing member
//  never sees it. The flags are read with the person's store; until they are known an approved person waits
//  on the canvas, as for "you're in".
//
//  App Review 5.1.2(i) (29 Dec): a person who would land on the journal without having agreed to the companies' list as
//  it stands now (they were in before the agreement existed, or the list changed) gets the privacy page once, then the
//  journal. The first run asks its own people itself (`LiveFirstRunHost`).
//
//  The old home, onboarding and sign-in gate are not reachable from here; debug builds can still open them
//  with `-OldHome`.
//
import SwiftUI

struct NewAppRoot: View {
    /// What the root shows for a session state.
    enum Screen: Equatable {
        /// Still being read: nothing to show yet.
        case blank
        /// The session could not be read: the phone has not been unlocked since it started, or the Keychain refused. It is read again on the next active scene.
        case locked
        /// PI0. `returning` is "welcome back"; `endedByServer` says the session ended on its own.
        case signIn(returning: Bool, endedByServer: Bool)
        /// PI1 and PI2: the promise, the ticket, the tear and "you're in" (up to the person's "begin").
        case inviteGate
        case paused
        /// The person's store could not be opened.
        case storeFailed
        /// ON-3–9: the first run's questions on the live seam (FR.b1.root).
        case firstRun
        /// ON-5 on its own, once, for someone already in who has not agreed to the companies' list (App Review 5.1.2(i)).
        case agreement
        case journal
        /// PX: this build is too old for the server. Shown over every other case, whatever the session is doing.
        case updateRequired
    }

    /// The person's flags the root routes on, read together from their store: nil fields while not known.
    struct Flags: Equatable {
        var youreInSeen: Bool?
        var firstRun: Store.PersonFlags.FirstRun?
        /// The flags are being read from an open store: a member waits on the canvas rather than flash the journal
        /// before the first run (made member mid-flow) shows. Only while the read is in flight: a read that finished
        /// with nothing (unreadable flags) sends a member to the journal, never a blank screen with nothing to press.
        var flagsPending = false
        /// The read finished on an open store: a nil is then a known answer (unreadable), never a reason to wait.
        var flagsRead = false
        /// Agreed to the companies' list as it stands now; nil while not known, which never asks.
        var agreed: Bool?
        /// Not a stored flag: the gate's door a signed-out person took to the sign-in page (change 39), carried
        /// here with the rest of what the root routes on.
        var door: FirstRunRoute.Door?
    }

    /// Which page a session lands on. `pendingCode` is nil until the Keychain has been asked (a signed-out
    /// phone waits on a blank canvas rather than flash sign-in before the gate). `gateHeld` is true from the
    /// moment the gate is up until the person presses "begin": the tear makes them a member before that, and
    /// the page must not be swapped for the journal under their finger. `updateRequired` (the version floor)
    /// wins over all of it: an old build can't do anything useful in any of those pages.
    static func screen(
        for state: Session.State?, pendingCode: Bool?, gateHeld: Bool, storeOpenFailed: Bool, youreInSeen: Bool? = true,
        firstRun: Store.PersonFlags.FirstRun? = nil, flagsPending: Bool = false, flagsRead: Bool = false,
        updateRequired: Bool = false, door: FirstRunRoute.Door? = nil, agreed: Bool? = nil
    ) -> Screen {
        if updateRequired {
            return .updateRequired
        }
        return sessionScreen(
            for: state, pendingCode: pendingCode, gateHeld: gateHeld, storeOpenFailed: storeOpenFailed,
            flags: Flags(youreInSeen: youreInSeen, firstRun: firstRun, flagsPending: flagsPending, flagsRead: flagsRead, agreed: agreed, door: door)
        )
    }

    /// A stable word for what each screen mounts (FR.b7b.shell: the signed-in journal screen mounts the tab shell).
    static func mounts(_ screen: Screen) -> String {
        switch screen {
        case .blank: "blank"
        case .locked: "locked"
        case .signIn: "signIn"
        case .inviteGate: "inviteGate"
        case .paused: "paused"
        case .storeFailed: "storeFailed"
        case .firstRun: "firstRun"
        case .agreement: "agreement"
        case .journal: "shell"
        case .updateRequired: "updateRequired"
        }
    }

    /// VoiceOver is told the screen changed when the update page replaces a page (it would otherwise keep
    /// reading where it was); never again while the page stays up.
    static func announcesUpdatePage(from old: Screen, to new: Screen) -> Bool {
        new == .updateRequired && old != .updateRequired
    }

    /// The update page just replaced another page: the brief player is stopped (PX has no player, so a brief
    /// left playing could never be stopped) and the answer says whether VoiceOver hears a new screen. Only the
    /// audio stops: the store, the outbox and the session stay as they are (decision 3).
    static func updatePageArrived(from old: Screen, to new: Screen, stopAudio: () -> Void) -> Bool {
        guard announcesUpdatePage(from: old, to: new) else { return false }
        stopAudio()
        return true
    }

    /// What the body routes on, read off the app's environment, so the version floor can't be left out of the call.
    static func screen(
        on platform: Platform.AppEnvironment, gateHeld: Bool, youreInSeen: Bool?, firstRun: Store.PersonFlags.FirstRun? = nil, flagsRead: Bool = true,
        door: FirstRunRoute.Door? = nil, agreed: Bool? = nil
    ) -> Screen {
        screen(
            for: platform.sessionState, pendingCode: platform.pendingInvite.hasCode,
            gateHeld: gateHeld, storeOpenFailed: platform.storeOpenFailed, youreInSeen: youreInSeen, firstRun: firstRun,
            flagsPending: platform.personFlags != nil && !flagsRead, flagsRead: platform.personFlags != nil && flagsRead,
            updateRequired: platform.updateRequired, door: door, agreed: agreed
        )
    }

    /// The page for the session alone (the version floor is down).
    private static func sessionScreen(
        for state: Session.State?, pendingCode: Bool?, gateHeld: Bool, storeOpenFailed: Bool, flags: Flags
    ) -> Screen {
        guard let state else { return .blank }
        if case .locked = state {
            return .locked
        }
        if case .signedOut = state, pendingCode == nil {
            return .blank
        }
        if let early = approvedHold(state, gateHeld: gateHeld, storeOpenFailed: storeOpenFailed, flags: flags)
            ?? memberHold(state, storeOpenFailed: storeOpenFailed, flags: flags) {
            return early
        }
        let route = FirstRunRoute.route(
            session: state, hasPendingCode: pendingCode ?? false, youreInSeen: !gateHeld && flags.youreInSeen == true,
            firstRun: resolvedFirstRun(state, flags: flags), door: flags.door
        )
        let page = mounted(route, state: state, storeOpenFailed: storeOpenFailed)
        return page == .journal && flags.agreed == false ? .agreement : page
    }

    /// The page for a launch-table route (the table decides where; this says what page shows there).
    private static func mounted(_ route: FirstRunRoute, state: Session.State, storeOpenFailed: Bool) -> Screen {
        switch route {
        case .blank:
            return .blank
        case let .signIn(returning):
            if case let .signedOut(_, reason) = state {
                return .signIn(returning: returning, endedByServer: reason == .revoked)
            }
            return .signIn(returning: returning, endedByServer: false)
        case .inviteGate, .youreIn:
            return .inviteGate
        case .paused:
            return .paused
        case .firstRun:
            return storeOpenFailed ? .storeFailed : .firstRun
        case .journal:
            return storeOpenFailed ? .storeFailed : .journal
        }
    }

    /// An approved person whose store failed gets the retry page; one whose flags are not known yet waits (never the
    /// journal, never the moment again, never the first question for someone past it), unless the gate is already up
    /// for them. Members never wait: an existing account goes to the journal.
    private static func approvedHold(_ state: Session.State, gateHeld: Bool, storeOpenFailed: Bool, flags: Flags) -> Screen? {
        guard case .signedIn(_, .approved) = state, !gateHeld else { return nil }
        if storeOpenFailed {
            return .storeFailed
        }
        if flags.youreInSeen == nil, !flags.flagsRead {
            return .blank
        }
        return flags.youreInSeen == true && flags.firstRun == nil && !flags.flagsRead ? .blank : nil
    }

    /// An approved person who was seen, whose first-run flags read finished with nothing: the questions resume on the kept
    /// answers (a person who had finished has every answer kept, so the page hands on at once).
    private static func resolvedFirstRun(_ state: Session.State, flags: Flags) -> Store.PersonFlags.FirstRun? {
        guard flags.firstRun == nil, flags.flagsRead, flags.youreInSeen == true, case .signedIn(_, .approved) = state else { return flags.firstRun }
        return Store.PersonFlags.FirstRun(started: true, done: false)
    }

    /// A member whose first-run flags are still being read waits on the canvas: one made member mid-flow must not see the
    /// journal for a moment before the questions. Once the read has finished (even with nothing: unreadable flags), a
    /// member with no first run to finish goes to the journal; a store that failed to open shows its retry page.
    private static func memberHold(_ state: Session.State, storeOpenFailed: Bool, flags: Flags) -> Screen? {
        guard case let .signedIn(_, access) = state, access == .member || access == .staff, !storeOpenFailed else { return nil }
        return flags.flagsPending && flags.firstRun == nil ? .blank : nil
    }

    /// A release build always opens this root. Debug builds do too, unless `-OldHome` asks for the old app.
    static func isDefault(arguments: [String], debug: Bool) -> Bool {
        !(debug && arguments.contains("-OldHome"))
    }

    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.openURL) private var openURL
    @State private var gateHeld = false
    /// This person's persisted "begin pressed" flag (`PersonFlags`, per person, erased on Log Out); nil until the store is open.
    @State private var youreInSeen: Bool?
    /// This person's first-run flags (started by "begin", done on leaving it); nil until the store is open.
    @State private var firstRun: Store.PersonFlags.FirstRun?
    /// The flags task for the open store has finished (whatever it found): a member no longer waits on them.
    @State private var flagsRead = false
    /// Whether this person agreed to the companies' list as it stands now; nil until the store is open.
    @State private var agreed: Bool?
    /// Only the hand-off in this launch pops the first episode; never persisted.
    @State private var celebrate = false
    /// The gate's door a signed-out person took to the sign-in page (change 39). Only this launch; gone when they
    /// come back to the gate, and once the gate has opened the waitlist for them.
    @State private var door: FirstRunRoute.Door?
    /// The deletion the privacy page can start (App Review 5.1.1(v)). The erase takes that page off screen, so the
    /// goodbye is drawn here, over whatever the root shows, until the session ends.
    @State private var leaving: AccountDeletionModel?

    var body: some View {
        let screen = Self.screen(
            on: platform, gateHeld: gateHeld, youreInSeen: youreInSeen, firstRun: firstRun, flagsRead: flagsRead, door: door, agreed: agreed
        )
        Group {
            switch screen {
            case .updateRequired:
                // replaces the page outright, so the journal's own covers (the account page) go with it
                ForceUpdateScreen(model: ForceUpdateModel(open: { openURL($0) }))
            case let .signIn(returning, endedByServer):
                // the splash or welcome back; the session's new state moves the app on, the page needs no hand-off
                // through one of the gate's doors, the page keeps "have an invite code?", which leads back to the gate
                SignInHost(returning: returning || endedByServer, backToGate: door == nil ? nil : { door = nil })
            case .inviteGate:
                InviteGateHost(
                    signIn: { asked in
                        // the gate is leaving for the sign-in page: nothing is held under it
                        gateHeld = false
                        door = asked
                    },
                    cameForWaitlist: {
                        defer { door = nil }
                        return door == .waitlist
                    },
                    finished: { begin() }
                )
                .onAppear { gateHeld = true }
            case .paused:
                PausedView()
            case .storeFailed:
                StoreFailedView { platform.retryOpeningStore() }
            case .firstRun:
                LiveFirstRunHost { finishFirstRun() }
                    .accessibilityIdentifier("newapp.firstrun")
            case .agreement:
                LivePrivacyVisit { agree() }
                    .accessibilityIdentifier("newapp.agreement")
            case .journal:
                // FR.b7b.shell: the journal screen is the tab shell (`mounts(.journal) == "shell"`), its journal tab the live journal
                LiveShellRoot(celebrate: celebrate)
                    .accessibilityIdentifier("newapp.signedin")
            case .locked:
                Text("retrospect can't read your sign-in yet. unlock your phone and open it again.")
                    .rText(.bodyReading)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RColor.backgroundCanvas.ignoresSafeArea())
                    .accessibilityIdentifier("newapp.locked")
            case .blank:
                RColor.backgroundCanvas.ignoresSafeArea()
            }
        }
        .animation(RMotion.snappy, value: screen)
        .environment(\.accountLeaving) { leaving = $0 }
        .overlay {
            // account deleted from the privacy page: the goodbye covers the root until the session ends
            if leaving?.state == .goodbye {
                GoodbyeView().transition(.opacity.animation(RMotion.standard(RNumber.motionDurationBase)))
            }
        }
        .animation(RMotion.standard(RNumber.motionDurationBase), value: leaving?.state == .goodbye)
        .onChange(of: screen) { old, new in
            if Self.updatePageArrived(from: old, to: new, stopAudio: { platform.playback?.unload() }) {
                AccessibilityNotification.ScreenChanged().post()
            }
        }
        .task { await platform.pendingInvite.refresh() }
        #if DEBUG
        // B.test-signin: a debug launch that asks for it (`-TestSignIn`) signs in a test account; otherwise nothing.
        .task { _ = await Session.TestSignIn.runIfAsked(on: platform) }
        #endif
        .task(id: flagsIdentity) {
            let identity = flagsIdentity
            // a different store (or none): the last person's values go first, so nobody is routed on them; then both
            // flags are read and set together (never a moment with one known and the other not). A read for a store
            // that has since changed hands is dropped (this task was cancelled), so an older read never overwrites a newer one.
            (youreInSeen, firstRun, flagsRead, agreed) = (nil, nil, false, nil)
            celebrate = false
            var (seen, flags) = await readFlags()
            if identity != nil, seen == nil || flags == nil {
                // one automatic re-read before a nil is routed on (cancelled with the task)
                try? await ContinuousClock().sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                (seen, flags) = await readFlags()
            }
            guard !Task.isCancelled else { return }
            let kept = await platform.personFlags?.aiConsent()
            guard !Task.isCancelled else { return }
            let hasAgreed = identity == nil ? nil : LiveFirstRunHost.Step.hasAgreed(kept)
            (youreInSeen, firstRun, flagsRead, agreed) = (seen, flags, Self.readCounts(forStore: identity), hasAgreed)
        }
        // the waiting code is read again whenever something that can change it happens
        .onChange(of: platform.sessionState) { _, state in
            if case .signedOut? = state {
                gateHeld = false // a person who left mid-tear leaves nothing held for the next
                door = nil // and a door one person took is never the next person's
                leaving = nil // the goodbye goes with the session it said goodbye to
            }
            Task { await platform.pendingInvite.refresh() }
        }
        .onChange(of: platform.invites.ticket) { Task { await platform.pendingInvite.refresh() } }
        .onChange(of: platform.invites.previewFace) { Task { await platform.pendingInvite.refresh() } }
        // a code kept for the signed-in check ("sign in to check it", f190): the gate stays, whatever door was taken
        .onChange(of: platform.invites.hasPendingCode) { Task { await platform.pendingInvite.refresh() } }
    }

    private func readFlags() async -> (Bool?, Store.PersonFlags.FirstRun?) {
        let seen = await platform.youreInSeen()
        let flags = await platform.personFlags?.firstRun()
        return (seen, flags)
    }

    /// A finished read counts only for an open store: with none there is nothing to read, so the store opening later starts pending.
    static func readCounts(forStore identity: ObjectIdentifier?) -> Bool { identity != nil }

    /// Changes when a different person's store (and so flags object) is open, so the flag is read for them.
    private var flagsIdentity: ObjectIdentifier? {
        platform.personFlags.map { ObjectIdentifier($0) }
    }

    /// What a flag write ("begin", leaving the first run) came to, decided after its awaits.
    enum Written: Equatable {
        /// No store open, or the store refused: the root asks for the store again.
        case failed
        /// The write landed in this person's store and the root may route on it.
        case landed(Store.PersonFlags.FirstRun)
        /// The store changed hands while the write ran (sign-out, another sign-in): the write went to the old
        /// person's store, or nowhere, and the root must not route the new person on it. Their own task reads their flags.
        case stale
    }

    static func celebrates(after written: Written) -> Bool {
        if case .landed = written {
            return true
        }
        return false
    }

    /// "begin" on `flags` (the store open when it was pressed): seen, and the first run started, in one store. Whether
    /// the root may route on the answer is `isCurrent()`, asked after the awaits: only the person who pressed it is routed.
    static func begin(on flags: Store.PersonFlags?, isCurrent: @MainActor @Sendable () -> Bool) async -> Written {
        guard let flags, await flags.markYoureInSeen(), await flags.markFirstRunStarted() else {
            return isCurrent() ? .failed : .stale
        }
        let read = await flags.firstRun() ?? Store.PersonFlags.FirstRun(started: true, done: false)
        return isCurrent() ? .landed(read) : .stale
    }

    /// Leaving the first run on `flags` (the store open when the page handed on): done. The page has nothing left
    /// to press, so a write that failed is still `.landed` for the root to move on (and the store asked for again);
    /// `failed` is reported through `retry`. A store that changed hands meanwhile is `.stale`, as for "begin".
    static func finishFirstRun(
        on flags: Store.PersonFlags?, started: Bool?, isCurrent: @MainActor @Sendable () -> Bool, retry: @MainActor () -> Void
    ) async -> Written {
        let done = await flags?.markFirstRunDone() == true
        guard isCurrent() else { return .stale }
        if !done {
            retry()
        }
        return .landed(Store.PersonFlags.FirstRun(started: started ?? true, done: true))
    }

    /// "begin": remembered for this person on this phone (seen, and the first run started), then the gate lets go. One
    /// flags object for the whole call, so an account change in between can't land a write in the next person's store,
    /// and the root's state is set only while that object is still the open store's (never for the next person).
    /// Not remembered (no store open, or a write failed): the gate stays and "begin" can be pressed again, never dropped.
    private func begin() {
        let flags = platform.personFlags
        Task {
            switch await Self.begin(on: flags, isCurrent: { platform.personFlags === flags }) {
            case .failed:
                platform.reopenStore() // no store open, or one that can't be read: ask for it again, so 'begin' has a way forward
            case let .landed(read):
                firstRun = read
                youreInSeen = true
                gateHeld = false
            case .stale:
                break
            }
        }
    }

    /// The first run is over for this person on this phone: remembered, then the journal. The questions page hands on
    /// once and has nothing left to press, so the root moves on even when the flag couldn't be written (it asks for the
    /// store again): the next launch then reopens the questions with every answer kept, which hands straight on.
    /// A store that changed hands meanwhile is left alone: the new person's flags task routes them.
    private func finishFirstRun() {
        let flags = platform.personFlags // this person's store, captured now, as "begin" does
        let started = firstRun?.started
        Task {
            let written = await Self.finishFirstRun(
                on: flags, started: started, isCurrent: { platform.personFlags === flags }, retry: { platform.reopenStore() }
            )
            if written != .stale {
                celebrate = Self.celebrates(after: written)
            }
            if case let .landed(read) = written {
                agreed = true // nobody leaves the first run without agreeing (`Step.consentGate`)
                firstRun = read
            }
        }
    }

    /// "i agree" from someone already in: kept on the phone with the date, then the journal. A write that fails does not
    /// hold them: the next launch finds no agreement and asks again. A store that changed hands meanwhile is left alone.
    private func agree() {
        let flags = platform.personFlags
        Task {
            _ = await flags?.keepAIConsent(version: PrivacyModel.consentVersion)
            guard platform.personFlags === flags else { return }
            agreed = true
        }
    }
}
