//
//  LiveJournalRoot.swift
//  APP-ROOT: where the journal (JR-1) is mounted on the person's own data. It hands the page the live
//  journal the platform built for them on sign-in (nil for the moment between sign-in and the store opening,
//  when the page shows its empty canvas) and the person's local day, read again whenever the app comes back
//  or the clock changes, which builds a new page and a new load so yesterday never stays up as "today".
//  Coming back on the same day refreshes the live journal in place instead (P09.live, `LiveJournalData.refresh`).
//  The drawer button opens the drawer (JR-3) on the person's real entries (`JournalRootModel`), first home's too; its foot opens
//  settings, whose account page is the one place to sign out. A drawer row, or the thread's "open this entry", pushes
//  JR-4 over the drawer (JR.live.entry).
//
import SwiftUI

struct LiveJournalRoot: View {
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Self.day()
    @State private var account = AccountPresenter()
    @State private var doneDay: String?
    /// The flags have been read for this person: until then the shell keeps what it assumed about first home (F274).
    @State private var doneDayRead = false
    @State private var tease: TeaseModel?
    /// First home's sheet went down with the episode playing: the shell's bottom mini player shows it (item 10, F274).
    @State private var docked = false
    /// The account's first name (Apple or Google sign-in), read before first home shows; nil when the account has none.
    @State private var accountName: String?
    /// What Retro learned, for first home's card (read from the You understanding).
    private var learned: FirstDayLearned {
        welcome.learned
    }

    /// F658: the welcome card for a day the journal is empty (first home has its own), on the same learned lines.
    @State private var welcome = JournalWelcome(learned: FirstDayLearned())
    @Environment(\.shellSelectTab) private var selectTab
    @Environment(\.shellFirstHome) private var setFirstHome
    /// Set by the tab shell: false while another tab is up, so the first-home player collapses (FR.b7b.shell).
    @Environment(\.shellTab) private var shellTab
    var celebrate = false

    var body: some View {
        @Bindable var account = account
        Group {
            if let journal = platform.journalData {
                // a new person (a new journal object) is a new model: never the last person's drawer. First home sits in
                // the same stack, so its drawer button and the edge swipe open the drawer, and settings is under its
                // foot (post-alpha item 7: first home had no drawer, and its button only opened the account page)
                LiveJournalMount(journal: journal, today: today, firstHome: firstHome, welcome: welcome)
                    .id(ObjectIdentifier(journal))
            } else if let firstHome {
                // the moment between sign-in and the store opening: no drawer yet, so the button opens settings
                firstHome { [account] in account.show() }
            } else {
                // the moment between sign-in and the store opening: the page's empty canvas
                JournalPageContainer(today: today, openDrawer: { [account] in account.show() })
            }
        }
        .environment(\.openAccount) { [account] in account.show() }
        .environment(\.journalData, platform.journalData)
        .environment(\.briefShapes, platform.person?.briefShapes)
        // the unfinished journal, in this person's own store (J3): never another person's
        .environment(\.journalDrafts, platform.person?.personFlags)
        // the person's player (C26.1): built with their journal, unloaded and dropped on sign-out
        .environment(\.playback, platform.playback)
        .fullScreenCover(isPresented: $account.isShown) {
            // a cover is its own presentation: the shell's sheet host can't reach it, so sign-out's sheet needs its own host
            LiveSettingsRoot { account.isShown = false }
                .environment(\.rSheetHostAbove, false)
        }
        .task(id: platform.personFlags.map { ObjectIdentifier($0) }) {
            doneDay = nil
            doneDayRead = false
            docked = false
            let day = await platform.personFlags?.firstRunDoneDay()
            guard !Task.isCancelled else { return }
            // F658: the name is for the welcome card on any empty day, not only the first
            accountName = await platform.session.signedInCredentials?.firstName
            guard !Task.isCancelled else { return }
            welcome.name = SetupRecap.name(fromAccount: accountName)
            welcome.openYou = { [selectTab] in selectTab(.you) }
            if day == today {
                await platform.person?.firstEpisode.refresh()
            }
            guard !Task.isCancelled else { return }
            doneDay = day
            doneDayRead = true
        }
        // first home is up: the shell's mini-player steps aside (the journal's episode row is the one player). Said only
        // once read: an early "no" would raise the bottom mini player under the paywall's fading one (F274)
        .onChange(of: firstHomeReport, initial: true) { _, showing in
            if let showing {
                setFirstHome(showing)
            }
        }
        .onDisappear { setFirstHome(false) }
        // what Retro learned, for the card: read when first home is up, and again when this tab
        // returns (You may have filled understanding meanwhile); unreadable leaves the card without it
        .task(id: learnedTaskID) {
            await readLearned()
        }
        .onChange(of: shellTab.isShown) { _, shown in
            // F658: on a later day, read again only while the welcome has nothing to show
            guard shown, firstHomeUp || learned.areas.isEmpty else { return }
            Task { await readLearned() }
        }
        .onDisappear {
            tease?.pageLeft()
            tease = nil
            platform.playback?.unload()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            let day = Self.day()
            if day == today {
                // the same day: look at the server again (at most once a minute; the page stays as it is)
                let data = platform.journalData
                Task { await data?.refresh() }
            } else {
                today = day
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Self.day()
        }
    }

    /// First home (ON-13) on today's recap, given what its drawer button opens; nil on any day but the first.
    private var firstHome: ((_ openDrawer: @escaping () -> Void) -> FirstHomePage)? {
        guard let recap = Self.firstHomeRecap(doneDay: doneDay, today: today, accountName: accountName) else { return nil }
        return { openDrawer in
            FirstHomePage(
                recap: recap, celebrate: celebrate, today: today,
                canPlay: canPlay, openDrawer: openDrawer,
                learned: learned, openYou: { selectTab(.you) },
                makePlayer: makePlayer,
                // F274: the sheet went down playing: the bottom mini player is the one player now
                onDocked: { docked = true },
                isShown: !account.isShown && shellTab.isShown
            )
        }
    }


    static func firstHomeRecap(doneDay: String?, today: String, accountName: String?) -> SetupRecap? {
        doneDay == today ? SetupRecap.make(accountName: accountName) : nil
    }

    /// What the journal tells the shell about first home: nil until the flags are read.
    private var firstHomeReport: Bool? {
        Self.firstHomeReport(read: doneDayRead, up: firstHomeUp, docked: docked)
    }

    /// First home holds the bottom mini player back until its own sheet has gone down into it (F274: one player).
    static func firstHomeReport(read: Bool, up: Bool, docked: Bool) -> Bool? {
        read ? up && !docked : nil
    }

    /// First home is up: the account finished first run today.
    private var firstHomeUp: Bool {
        doneDay != nil && doneDay == today
    }

    /// Reads again for a new person's data, and once first home comes up.
    private var learnedTaskID: ObjectIdentifier? {
        // F658: read on every day: the journal's welcome card shows what Retro notices
        guard let you = platform.person?.youData else { return nil }
        return ObjectIdentifier(you)
    }

    /// Reads what Retro learned into the card. A read that comes back empty or unreadable never clears
    /// lines already shown (a later read fills the card; nothing is invented).
    private func readLearned() async {
        guard let you = platform.person?.youData else { return }
        let known = await you.whatIKnow().value
        guard !Task.isCancelled else { return }
        if known != nil || learned.areas.isEmpty {
            learned.set(known)
        }
    }

    private var canPlay: Bool {
        guard platform.playback != nil, case .ready = platform.person?.firstEpisode.state else { return false }
        return true
    }

    private func makePlayer(onCollapse: @escaping () -> Void) async -> PlayerSheetModel? {
        guard let person = platform.person, let playback = platform.playback,
              case let .ready(item, title, _) = person.firstEpisode.state else { return nil }
        let model = TeaseModel(
            episodeID: item.id, title: title, podcasts: person.podcastsData,
            playback: playback, limit: nil, onEnded: onCollapse
        )
        tease = model
        await model.load()
        guard !Task.isCancelled, platform.person === person else {
            model.pageLeft()
            playback.unload()
            return nil
        }
        return model.sheet
    }

    /// The person's local day, `YYYY-MM-DD`: the same day the repository asks the server for.
    static func day(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        Store.Outbox.day(of: now, in: timeZone)
    }
}

/// The journal with its drawer (JR-3) behind it, for one person. Owns that person's `JournalRootModel`.
private struct LiveJournalMount: View {
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.openAccount) private var openAccount
    @State private var model: JournalRootModel
    let journal: LiveJournalData
    let today: String
    /// First home in the journal's place (the first day), given the drawer's opener; nil: JR-1.
    let firstHome: ((_ openDrawer: @escaping () -> Void) -> FirstHomePage)?
    /// F658: the welcome card on an empty day.
    let welcome: JournalWelcome?

    init(
        journal: LiveJournalData, today: String,
        firstHome: ((_ openDrawer: @escaping () -> Void) -> FirstHomePage)? = nil, welcome: JournalWelcome? = nil
    ) {
        self.journal = journal
        self.today = today
        self.firstHome = firstHome
        self.welcome = welcome
        _model = State(initialValue: JournalRootModel(journal: journal))
    }

    var body: some View {
        @Bindable var model = model
        JournalDrawerStack(path: $model.path, isOpen: $model.isDrawerOpen) { onHomeIndicator in
            DrawerPage(model: model.drawer, onHomeIndicator: onHomeIndicator, openAccount: openAccount)
        } journal: {
            Group {
                if let firstHome {
                    firstHome { [model] in model.openDrawer() }
                } else {
                    JournalPageContainer(
                        today: today,
                        openDrawer: { [model] in model.openDrawer() },
                        welcome: welcome,
                        openEntry: { [model] in model.open(id: $0.id) }
                    )
                }
            }
            .environment(\.journalData, journal)
            // the person's player (C26.1): built with their journal, unloaded and dropped on sign-out
            .environment(\.playback, platform.playback)
        } entry: { id in
            // delete only on live data: a save that never reached the server would lose the person's words
            // (edit arrives with JR.edit-delete.b)
            EntryScreen(
                id: id, data: model.entries, capabilities: EntryCapabilities(delete: true),
                onDelete: { model.entryDeleted(id: id) }, back: model.back
            )
        }
        .environment(\.entriesData, model.entries)
        // the delete went through (M10): the success haptic, not the warning one (the dialog already warned)
        .sensoryFeedback(RHaptic.confirm, trigger: model.deletes)
        .task(id: model.isDrawerOpen) { await model.reloadDrawer() }
    }
}

/// The journal tab's navigation stack: the journal with its drawer behind it, and JR-4 pushed over both.
/// Everything in it keeps clear of the shell's mini-player, which the stack would otherwise let cover the
/// composer (JR.mini-overlap).
struct JournalDrawerStack<Drawer: View, Journal: View, Entry: View>: View {

    @Binding var path: [String]
    @Binding var isOpen: Bool
    @ViewBuilder let drawer: (_ onHomeIndicator: Bool) -> Drawer
    @ViewBuilder let journal: () -> Journal
    @ViewBuilder let entry: (_ id: String) -> Entry
    /// F308: the journal's box takes this much above the bar; the shell rests its mini-player above it, but only
    /// while the journal itself is up (an entry pushed over it ends at the bar, with the player just above).
    @Environment(\.shellJournalLift) private var reportLift
    @State private var lift: CGFloat = 0
    /// F568: the stack's own word is one word for its whole life, so the journal page never takes it for a new one.
    @State private var liftWord = ShellWordOwner()

    var body: some View {
        NavigationStack(path: $path) {
            DrawerHost(isOpen: $isOpen, drawer: drawer, journal: journal)
                // f281: the box's shadow falls past the stack's foot into the bar's room, never cut square
                .shellStackUnclipped()
                // F308: no room is taken under the journal: its box stays at the bar and the mini-player rests above it
                .environment(\.shellJournalLift, ShellWord(owner: liftWord) { lift = $0 })
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: String.self) { id in
                    entry(id)
                        .shellMiniPlayerRoom()
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        // B.tab-swipe: an entry pushed over the journal keeps every sideways swipe off the pages and the drawer
        .shellReportsPushed(.journal, !path.isEmpty)
        // F570: with the drawer open or an entry pushed, the page under the Face ID lock is not the journal alone:
        // it dissolves in whole instead of line by line
        .transformPreference(LockArrivalStagedKey.self) { $0 = $0 && !isOpen && path.isEmpty }
        .onChange(of: ShellSwipeRule.journalLift(box: lift, entryPushed: !path.isEmpty), initial: true) { _, lift in reportLift(lift) }
    }
}
