import Foundation
@testable import Retrospect
import Testing

/// APP-ROOT: which page each session lands on, and that a release build opens the new root.
struct NewAppRootTests {
    @Test("only arriving from a first run in this launch celebrates")
    func celebratesOnlyLanded() {
        #expect(NewAppRoot.celebrates(after: .landed(done)))
        #expect(!NewAppRoot.celebrates(after: .failed))
        #expect(!NewAppRoot.celebrates(after: .stale))
    }

    private typealias Flags = Store.PersonFlags.FirstRun
    /// The flags of a person whose first run is over: the rows below that are about the journal, not the first run.
    private let done = Flags(started: true, done: true)

    private func screen(
        _ state: Session.State?, code: Bool? = false, held: Bool = false, failed: Bool = false, seen: Bool? = true,
        flags: Store.PersonFlags.FirstRun? = Flags(started: true, done: true), flagsPending: Bool = false, flagsRead: Bool = false,
        updateRequired: Bool = false, agreed: Bool? = nil
    ) -> NewAppRoot.Screen {
        NewAppRoot.screen(
            for: state, pendingCode: code, gateHeld: held, storeOpenFailed: failed, youreInSeen: seen, firstRun: flags, flagsPending: flagsPending,
            flagsRead: flagsRead, updateRequired: updateRequired, agreed: agreed
        )
    }

    private func signedIn(_ access: Session.AccessState) -> Session.State {
        .signedIn(userID: "u", access: access)
    }

    @Test("nothing read yet is blank; a locked phone says so, and is never taken for signed out")
    func blankAndLocked() {
        #expect(screen(nil) == .blank)
        #expect(screen(.locked) == .locked)
    }

    @Test("signed out (change 39): a new phone lands on the gate, one that signed in before on welcome back; an unread Keychain waits on a blank page")
    func signedOut() {
        let new = Session.State.signedOut(hasSignedInBefore: false, reason: .none)
        #expect(screen(new) == .inviteGate)
        #expect(screen(.signedOut(hasSignedInBefore: true, reason: .revoked)) == .signIn(returning: true, endedByServer: true))
        #expect(screen(new, code: true) == .inviteGate)
        #expect(screen(new, code: nil) == .blank)
    }

    @Test("the gate's doors: 'already a member' shows welcome back, the waitlist the first-time sign-in; a code that arrives is the gate again")
    func signedOutDoors() {
        let new = Session.State.signedOut(hasSignedInBefore: false, reason: .none)
        func door(_ door: FirstRunRoute.Door?, code: Bool? = false) -> NewAppRoot.Screen {
            NewAppRoot.screen(for: new, pendingCode: code, gateHeld: false, storeOpenFailed: false, door: door)
        }
        #expect(door(.member) == .signIn(returning: true, endedByServer: false))
        #expect(door(.waitlist) == .signIn(returning: false, endedByServer: false))
        #expect(door(.member, code: true) == .inviteGate)
        #expect(door(.member, code: nil) == .blank)
    }

    @Test("signed out, the root never mounts the journal, the first run, or a signed-in page: whatever the flags, the hold or the door say")
    func signedOutNeverInside() {
        let flags: [Flags?] = [nil, Flags(started: true, done: false), Flags(started: true, done: true)]
        for before in [false, true] {
            for code in [Bool?.none, false, true] {
                for held in [false, true] {
                    for seen in [Bool?.none, false, true] {
                        for flag in flags {
                            for read in [false, true] {
                                for door in [FirstRunRoute.Door?.none, .member, .waitlist] {
                                    let landed = NewAppRoot.screen(
                                        for: .signedOut(hasSignedInBefore: before, reason: .none), pendingCode: code, gateHeld: held,
                                        storeOpenFailed: false, youreInSeen: seen, firstRun: flag, flagsPending: !read, flagsRead: read, door: door
                                    )
                                    #expect(["blank", "signIn", "inviteGate"].contains(NewAppRoot.mounts(landed)), "\(landed)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("a person who is not let in never sees the journal: waitlisted and unknown land on the gate")
    func notLetInGoesToTheGate() {
        #expect(screen(signedIn(.waitlisted)) == .inviteGate)
        #expect(screen(signedIn(.unknown)) == .inviteGate)
        #expect(screen(signedIn(.waitlisted), failed: true) == .inviteGate, "a failed store is not the gate's problem")
    }

    @Test("suspended is the paused page")
    func suspended() {
        #expect(screen(signedIn(.suspended)) == .paused)
    }

    @Test("let in lands on the journal; the tear keeps the gate up until 'begin'")
    func letIn() {
        for access in [Session.AccessState.approved, .member, .staff] {
            #expect(screen(signedIn(access)) == .journal)
        }
        #expect(screen(signedIn(.approved), held: true) == .inviteGate, "the tear made them a member; the page stays until begin")
        #expect(screen(signedIn(.member), held: true) == .journal)
    }

    @Test("approved and not yet seen on this phone shows the moment; unknown waits; a failed store retries")
    func approvedSeenFlag() {
        #expect(screen(signedIn(.approved), seen: false) == .inviteGate)
        #expect(screen(signedIn(.approved), seen: nil) == .blank)
        #expect(screen(signedIn(.approved), seen: true) == .journal)
        #expect(screen(signedIn(.approved), failed: true, seen: nil) == .storeFailed)
        #expect(screen(signedIn(.member), seen: nil) == .journal, "members never wait on the flag")
    }

    @Test("FR.b1.root: begin leads into the first run; done leads out; flags not known yet hold the canvas; the store's failure wins")
    func firstRun() {
        let mid = Flags(started: true, done: false)
        #expect(screen(signedIn(.approved), seen: true, flags: mid) == .firstRun)
        #expect(screen(signedIn(.approved), seen: true, flags: Flags(started: false, done: false)) == .firstRun)
        #expect(screen(signedIn(.approved), seen: true, flags: nil) == .blank, "never the first question for someone past it, never the journal")
        #expect(screen(signedIn(.approved), seen: true, flags: done) == .journal)
        #expect(screen(signedIn(.approved), seen: false, flags: mid) == .inviteGate, "the moment comes first")
        #expect(screen(signedIn(.approved), held: true, flags: mid) == .inviteGate, "the gate stays up until begin")
        #expect(screen(signedIn(.approved), failed: true, flags: mid) == .storeFailed)
        #expect(screen(signedIn(.approved), seen: true, flags: mid, updateRequired: true) == .updateRequired)
    }

    @Test("FR.b1.root: a read that finished with no store open does not count, so the store opening later starts pending (CodeRabbit #272)")
    func readWithNoStoreDoesNotCount() {
        #expect(!NewAppRoot.readCounts(forStore: nil))
        #expect(NewAppRoot.readCounts(forStore: ObjectIdentifier(NSObject())))
    }

    @Test("FR.youre-in: an approved person whose open store's flags are unreadable after the read gets the moment, never a blank page")
    func approvedWithUnreadableFlags() {
        let approved = signedIn(.approved)
        #expect(screen(approved, seen: nil, flags: nil, flagsRead: true) == .inviteGate, "read finished with nothing: the moment again")
        #expect(screen(approved, seen: nil, flags: nil, flagsRead: false) == .blank, "read in flight: blank, as before")
        #expect(screen(approved, seen: true, flags: nil, flagsRead: true) == .firstRun, "seen, first-run flags unreadable: the questions")
        #expect(screen(approved, seen: true, flags: nil, flagsRead: false) == .blank)
        #expect(screen(approved, failed: true, seen: nil, flags: nil, flagsRead: true) == .storeFailed, "a failed store keeps its retry page")
        #expect(screen(signedIn(.member), flags: nil, flagsPending: false) == .journal, "members are unchanged")
    }

    @Test("FR.b1.root: an existing member never sees the first run; one made member mid-flow finishes it")
    func membersAndTheFirstRun() {
        for access in [Session.AccessState.member, .staff] {
            #expect(screen(signedIn(access), flags: nil) == .journal, "no store: members never wait")
            #expect(screen(signedIn(access), flags: nil, flagsPending: true) == .blank, "flags being read: no journal flash before the first run")
            #expect(
                screen(signedIn(access), flags: nil, flagsPending: false) == .journal,
                "F1 (qa-272): the read finished with nothing (unreadable flags): never stranded on a blank screen"
            )
            #expect(screen(signedIn(access), flags: Flags(started: false, done: false), flagsPending: true) == .journal)
            #expect(screen(signedIn(access), flags: Flags(started: true, done: false), flagsPending: true) == .firstRun)
            #expect(screen(signedIn(access), failed: true, flags: nil, flagsPending: true) == .storeFailed)
            #expect(screen(signedIn(access), flags: Flags(started: false, done: false)) == .journal)
            #expect(screen(signedIn(access), flags: done) == .journal)
            #expect(screen(signedIn(access), flags: Flags(started: true, done: false)) == .firstRun)
            #expect(screen(signedIn(access), failed: true, flags: Flags(started: true, done: false)) == .storeFailed)
        }
        #expect(screen(signedIn(.waitlisted), flags: Flags(started: true, done: false)) == .inviteGate)
    }

    @Test("FR.b1.root: 'begin' writes both flags to the store it was pressed on and the root routes on them; no store is a failure to retry")
    @MainActor
    func beginWritesThisPersonsFlags() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "begin-\(UUID().uuidString)")
        let flags = Store.PersonFlags(database: database)
        #expect(await NewAppRoot.begin(on: flags, isCurrent: { true }) == .landed(Flags(started: true, done: false)))
        #expect(await flags.youreInSeen() == true)
        #expect(await NewAppRoot.begin(on: nil, isCurrent: { true }) == .failed)
        await flags.close()
        #expect(await NewAppRoot.begin(on: flags, isCurrent: { true }) == .failed, "a closed store: the gate stays, begin can be pressed again")
    }

    @Test(
        "FR.b1.root: the store changes hands while 'begin' or 'done' is being written: the write stays in the old person's store, the root never routes the new person on it"
    )
    @MainActor
    func switchingPersonMidWriteNeverRoutesTheNextPerson() async throws {
        let environment = Platform.AppEnvironment.preview(openDatabase: { try Store.LocalDatabase.inMemory(ownerUserID: $0) })
        await environment.sessionDidChange(to: "switch-a-\(UUID().uuidString)").value
        let a = try #require(environment.personFlags)
        // "begin" captured A's flags; A signs out and B signs in before the write is judged (what the root's guard is for)
        let begun = await NewAppRoot.begin(on: a, isCurrent: {
            // the switch lands in between: by the time the answer is read, B's store is open
            false
        })
        #expect(begun == .stale, "B must not have the gate let go or the first run started for A's press")
        #expect(await a.firstRun() == Flags(started: true, done: false), "A's own store did get the write")

        await environment.sessionWillChange().value
        await environment.sessionDidChange(to: "switch-b-\(UUID().uuidString)").value
        let b = try #require(environment.personFlags)
        #expect(await b.firstRun() == Flags(started: false, done: false), "B's store is untouched by A's begin")
        let current = { @MainActor @Sendable in environment.personFlags === a }
        #expect(await NewAppRoot.begin(on: a, isCurrent: current) == .stale, "judged against the open store: A's flags are no longer it")
        var retried = 0
        let finished = await NewAppRoot.finishFirstRun(on: a, started: true, isCurrent: current, retry: { retried += 1 })
        #expect(finished == .stale)
        #expect(retried == 0, "a store that changed hands is not asked for again on the new person's behalf")
        #expect(await b.firstRun() == Flags(started: false, done: false), "B's first run is not marked done by A's page")
        await environment.sessionWillChange().value
    }

    @Test("FR.b1.root: leaving the first run marks it done; when the write fails the root still moves on and asks for the store again")
    @MainActor
    func finishFirstRunMovesOn() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "finish-\(UUID().uuidString)")
        let flags = Store.PersonFlags(database: database)
        _ = await flags.markFirstRunStarted()
        var retried = 0
        #expect(await NewAppRoot.finishFirstRun(on: flags, started: true, isCurrent: { true }, retry: { retried += 1 }) == .landed(done))
        #expect(retried == 0)
        #expect(await flags.firstRun() == done)
        await flags.close()
        #expect(await NewAppRoot.finishFirstRun(on: flags, started: nil, isCurrent: { true }, retry: { retried += 1 }) == .landed(done))
        #expect(retried == 1, "the page has nothing left to press: the root moves on and the store is asked for")
    }

    @Test("App Review 5.1.2(i): someone already in who has not agreed is asked once before the journal; nobody else is")
    func agreementBeforeTheJournal() {
        for access in [Session.AccessState.member, .staff, .approved] {
            #expect(screen(signedIn(access), flagsRead: true, agreed: false) == .agreement)
            #expect(screen(signedIn(access), flagsRead: true, agreed: true) == .journal)
            #expect(screen(signedIn(access), flagsRead: true, agreed: nil) == .journal, "not known is never a question")
        }
        // the first run asks for itself, and every page that is not the journal is left alone
        #expect(screen(signedIn(.approved), flags: Flags(started: true, done: false), flagsRead: true, agreed: false) == .firstRun)
        #expect(screen(signedIn(.waitlisted), agreed: false) == .inviteGate)
        #expect(screen(signedIn(.suspended), agreed: false) == .paused)
        #expect(screen(signedIn(.member), failed: true, agreed: false) == .storeFailed)
        #expect(screen(signedIn(.member), updateRequired: true, agreed: false) == .updateRequired)
        #expect(NewAppRoot.mounts(.agreement) == "agreement")
    }

    @Test("a store that cannot be opened is its own page with a retry, only where the journal would show")
    func storeFailed() {
        #expect(screen(signedIn(.member), failed: true) == .storeFailed)
        #expect(screen(signedIn(.member), failed: false) == .journal)
    }

    @Test("a release build always opens the new root; debug does unless -OldHome")
    func releaseDefault() {
        #expect(NewAppRoot.isDefault(arguments: [], debug: false))
        #expect(NewAppRoot.isDefault(arguments: ["-OldHome"], debug: false), "-OldHome is a debug escape only")
        #expect(NewAppRoot.isDefault(arguments: [], debug: true))
        #expect(!NewAppRoot.isDefault(arguments: ["-OldHome"], debug: true))
    }

    @Test("PLP.1b: the old podcast hooks are off under the new root and on only for debug -OldHome")
    func oldPodcastHooks() {
        #expect(!RetrospectApp.oldHooksActive(usesNewApp: true), "the new root: no old podcast cover, observer or scheduling")
        #expect(RetrospectApp.oldHooksActive(usesNewApp: false), "the old home keeps them as before")
        let release = NewAppRoot.isDefault(arguments: [], debug: false)
        #expect(!RetrospectApp.oldHooksActive(usesNewApp: release), "a release build never runs them")
        let oldHome = NewAppRoot.isDefault(arguments: ["-OldHome"], debug: true)
        #expect(RetrospectApp.oldHooksActive(usesNewApp: oldHome), "debug -OldHome behaves exactly as before")
    }

    @Test("FR.b7b.shell: the journal screen mounts the shell; every other case keeps its own tag")
    func mountsTags() {
        #expect(NewAppRoot.mounts(.journal) == "shell")
        let others: [(NewAppRoot.Screen, String)] = [
            (.blank, "blank"), (.locked, "locked"), (.signIn(returning: false, endedByServer: false), "signIn"),
            (.signIn(returning: true, endedByServer: true), "signIn"), (.inviteGate, "inviteGate"), (.paused, "paused"),
            (.storeFailed, "storeFailed"), (.firstRun, "firstRun"), (.updateRequired, "updateRequired"),
        ]
        for (screen, tag) in others {
            #expect(NewAppRoot.mounts(screen) == tag)
        }
        #expect(Set(others.map(\.1)).count == 8, "tags are stable words, one per case")
    }
}
