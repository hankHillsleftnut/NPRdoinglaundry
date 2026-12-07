//
//  JournalPage.swift
//  P09 JR-1: the journal (docs/team/ui/P09.md; Paper 1FKB-0 on "06 · everything · latest",
//  ios-handoff.md §3). The top bar (C17) with the drawer button and the inky title; the offline
//  line under it when there's no connection; today's brief (C26) anchored under the bar, 12
//  below it, becoming the slim bar as the thread scrolls; the thread in one scroll view, oldest
//  at the top and newest at the bottom (anchored there), your journals as plain page text with
//  their date, time and saving state (RJournalEntry) and their long-press menu (C20), the one
//  guess (C28); the voice composer (C14) pinned above the tab bar as "new journal", with no mic
//  until voice capture exists (`voice`), opening into the writing page over the brief and the
//  thread on a tap (J2), its corner the checkmark that completes the journal and its "discard" the
//  way out (confirmed when there are words); the unfinished words are kept across an app kill in the
//  person's own store (J3, `\.journalDrafts`); the top edge
//  blurred under the bar and the bottom under the composer (UI0.1). Loading shows the thread's
//  skeleton after 400ms (C39.1); a failed load shows the error with try again (C39.3) and the
//  composer still works. Margins 24 (20 on SE). The sheet host sits at the page
//  root; the brief's play plays it through the one player (`\.playback`, C26.1), and the card's
//  body (or a play with no sound to play) opens JR-2 (`BriefSheet`) over the same player. Data comes only
//  through `Flows.JournalData` (`\.journalData`), sample or live.
//
import SwiftUI
import UIKit

/// Reads the flow from the environment and builds the page on it.
struct JournalPageContainer: View {
    /// The person's local day, `YYYY-MM-DD`.
    let today: String
    /// The drawer button's action (JR-3 is not mounted yet: the app root points it at the account page).
    /// Nil draws it inert (first home in the sample flow, FH-Q6 A).
    var openDrawer: (() -> Void)? = {}
    /// ON-13 first home (FH.home): the welcome, the setup recap and the ready first episode.
    var firstDay: FirstDay?
    /// F658: the welcome card on any later day the journal is empty.
    var welcome: JournalWelcome?
    /// The composer's mic. Off by default: nothing records yet, and a mic that keeps nothing
    /// would lose spoken words (decision 4, no dead controls).
    var voice = false
    /// The brief card's sheet when the host has one (JR-2); nil: JR-2 over the live player.
    var openBrief: (() -> Void)?
    /// The brief card's play when the host has its own player for it (the demo's shell, S5 A and B); nil: the one player.
    var playBrief: (() -> Void)?
    /// The thread's long-press "open this entry ›" (JR-4). Nil: the menu offers copy only (add-only, JR.live.entry).
    var openEntry: ((Flows.Journal.Entry) -> Void)?
    @Environment(\.journalData) private var data
    /// The person's player (nil on the sample page without one: the play opens no sheet).
    @Environment(\.playback) private var playback
    @Environment(\.briefShapes) private var shapes
    @Environment(\.journalDrafts) private var drafts

    var body: some View {
        if let data {
            // a new data source, a new player or a new day builds a new page and model
            JournalPage(model: model(for: data))
                .id(PageIdentity(
                    data: ObjectIdentifier(data),
                    player: playback.map { ObjectIdentifier($0) },
                    today: today,
                    firstDay: firstDay != nil,
                    drafts: drafts.map { ObjectIdentifier($0) }
                ))
        } else {
            // outside the app (a preview without the seam): nothing to show yet
            RColor.backgroundCanvas.ignoresSafeArea()
        }
    }
}

extension JournalPageContainer {
    private func model(for data: any Flows.JournalData) -> JournalViewModel {
        let model = JournalViewModel(data: data, today: today, shapes: shapes)
        model.openDrawer = openDrawer
        model.firstDay = firstDay
        model.welcome = welcome
        model.openBrief = openBrief
        model.playBrief = playBrief
        model.openEntry = openEntry
        model.voice = voice
        model.playback = playback
        model.drafts = drafts
        // 24b: on the person's live journal, Retro's words and the topic breaks come from the server's threads
        if let live = data as? LiveJournalData, let threads = live.threads {
            model.threadSource = Flows.ServerThreadSource(threads: threads, fallback: Flows.EntriesThreadSource(data: data))
            model.topicBreaks = Flows.ServerTopicBreaks(threads: threads)
        }
        return model
    }
}

private struct PageIdentity: Hashable {
    let data: ObjectIdentifier
    let player: ObjectIdentifier?
    let today: String
    /// First home in or out: the host dropping the first day builds a fresh page (FH.home.b).
    let firstDay: Bool
    /// The person's draft store: another person's never carries this one's words.
    let drafts: ObjectIdentifier?
}

struct JournalPage: View {
    @State private var model: JournalViewModel
    @State private var composerHeight: CGFloat = 0
    @State private var threadPosition = ScrollPosition(edge: .bottom)
    @State private var threadRoom: CGFloat = 0
    @State private var threadHeight: CGFloat = 0
    /// F345: the first day's welcome card, as tall as it is drawn.
    @State private var recapHeight: CGFloat = 0
    @State private var headerCollapsed = false // F541 V1: the title as drawn (JournalHeaderFollow) and the top edge

    static let composerBottomPadding = RDimension.space4
    @Environment(\.rCompactHeight) private var compactHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.shellTab) private var shellTab
    /// F308: the shell's mini-player rests above the box on this page; the thread's rows rest above them both.
    @Environment(\.shellMiniPlayerRoom) private var miniPlayerRoom
    @Environment(\.shellJournalLift) private var reportLift
    /// F299: the mini-player is this page's now-playing surface, so first home's episode card steps out.
    @Environment(\.shellJournalMiniPlayer) private var miniPlayerShows
    @State private var activationToken = 0
    @State private var guessVisit = JournalGuessVisit() // O1 A / B: the guesses answered, folded or thrown on this visit
    @Namespace private var briefGeometry

    init(model: JournalViewModel) {
        _model = State(initialValue: model)
    }

    private var margin: CGFloat {
        compactHeight ? RDimension.spaceListInset : RDimension.spaceScreenMargin
    }

    var body: some View {
        // A10: the thread is put together once for each pass (a sort and two tables), not once for each of the five
        // places that read it
        let items = model.thread
        return RSheetHost {
            VStack(spacing: RDimension.space0) {
                RTopBar(variant: .journal(title: "journal", collapsed: headerCollapsed, openDrawer: model.openDrawer))
                    // F570: after the lock the title develops in place, last
                    .rLockArrival(.title)
                    // F258: the thread passes under the title, never over it
                    .zIndex(1)
                if !model.isOnline {
                    ROfflineLine(copy: .page)
                        .padding(.horizontal, margin - RDimension.space3)
                }
                VStack(spacing: RDimension.space0) {
                    briefCard
                        // F570: after the lock the brief develops in place, with the box
                        .rLockArrival(.box)
                        // F258: the thread passes under the brief, never over it
                        .zIndex(Self.briefLayer)
                    thread(items)
                }
                // F299: first home's card steps out for the mini-player, and the day moves up into its place
                .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.snappy, value: miniPlayerShows)
                .accessibilityHidden(model.isWriting)
                // over the brief as well as the thread: the writing page takes them both
                .overlay(alignment: .bottom) {
                    JournalFoot(model: model, margin: margin) { composer(rows: items.count) } // O2 A, B: the one field
                        // F570: after the lock the box develops in place
                        .rLockArrival(.box)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            // the thread keeps the room of the bar at rest, whatever the page does
                            if !model.isWriting {
                                composerHeight = height
                            }
                        }
                }
            }
            .background(RColor.backgroundCanvas)
            .rMenuHost()
            // J3: throwing words away is asked once; an empty page just closes
            .rDialog(isPresented: $model.confirmingDiscard) {
                RDialog(
                    title: JournalViewModel.discardTitle,
                    line: JournalViewModel.discardLine,
                    confirmTitle: "discard it",
                    cancelTitle: "keep writing",
                    confirm: { model.discard() },
                    cancel: { model.confirmingDiscard = false }
                )
            }
            // inside the host: its request travels up by preference, so a sheet asked for outside
            // the host is never seen (the sheet never opened before C26.1)
            // F346: the brief rises as a card page, the same card as the player
            .rSheet(isPresented: $model.playerShown, detent: .card) {
                briefSheet
            }
            // a swipe down closes the sheet without its collapse: drop the sheet's model with it
            .onChange(of: model.playerShown) { _, shown in
                if !shown {
                    model.closeBrief()
                }
            }
        }
        // F570: under the Face ID lock this page arrives part by part (its lines, the box, the title) when it is
        // the page up with its thread on it; in any other state the root dissolves it in whole
        .preference(key: LockArrivalStagedKey.self, value: stagesLockArrival)
        .animation(RMotion.snappy, value: model.isOnline)
        .rOfflineAnnouncement(.page, isOffline: !model.isOnline)
        // offline is quiet by design: the event is recorded for tests, the haptic is nil
        .rFeedback(.offline, trigger: !model.isOnline, when: RFeedback.offlineFires)
        // M08's land: the confirm haptic once, for the entry this session watched arrive
        .rFeedback(.landed, trigger: model.landed, when: RFeedback.landedFires)
        .rEntrySavedAnnouncement(landed: model.landed)
        .rErrorHaptic(isFailing: model.failure != nil)
        .rErrorAnnouncement(model.failureLine, attempt: model.loadAttempts)
        // a guess answer that failed: the same haptic and announcement, once per failure
        .rErrorHaptic(isFailing: model.answerFailure != nil)
        .rErrorAnnouncement(
            model.answerFailure.map { $0.message ?? JournalViewModel.answerFailureLine },
            attempt: model.answerFailures
        )
        // a send that saved nothing: the words are back in the box; the same haptic and announcement
        .rErrorHaptic(isFailing: model.sendFailure != nil)
        .rErrorAnnouncement(model.sendFailure.map { _ in JournalViewModel.sendFailureLine }, attempt: model.sendFailures)
        // M08: an entry this session sent turning sent, whenever it happens
        .onChange(of: model.deliveries) { model.noteDeliveries() }
        // C26.1: the starting ring ends when the player answers the tap
        .onChange(of: model.player) { model.notePlayback() }
        .task {
            if shellTab.isShown {
                activationToken += 1
            }
            await model.restoreDraft()
            await model.loadIfNeeded()
        }
        // J3: the unfinished words are kept as they change, and at once when the app leaves
        .onChange(of: model.draft) { model.noteDraft() }
        .task(id: model.brief?.id) {
            await model.readShapeRecord()
            model.notePlayback()
        }
        .task(id: LookIdentity(token: activationToken, briefID: model.brief?.id, shown: shellTab.isShown)) {
            guard shellTab.isShown, activationToken > 0 else { return }
            await model.noteLook(token: activationToken)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, shellTab.isShown {
                activationToken += 1
            } else if phase == .inactive {
                model.notePosition(force: true)
                model.keepDraftNow()
            }
        }
        .onChange(of: shellTab.isShown) { _, shown in
            if shown {
                activationToken += 1
            }
        }
        // A9: the player's position is read in a view of its own, so its four ticks a second never run this body
        .background { JournalPositionNote(model: model) }
        // F308: the shell rests its mini-player above the box
        .onChange(of: composerHeight, initial: true) { _, height in reportLift(height) }
        // change 55: the brief stays docked while the keyboard is up for the box
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in model.composing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in model.composing = false }
        .modifier(JournalHeaderFollow(
            target: model.titleCollapsed, focused: model.boxFocused, draftEmpty: model.draft.isEmpty, keyboardUp: model.composing, drawn: $headerCollapsed
        ))
        .accessibilityIdentifier("screen.JR-1")
    }

    /// F570: the journal as the film shows it arriving: up, loaded, on an ordinary day, with nothing over it.
    private var stagesLockArrival: Bool {
        shellTab.isShown && !model.isLoading && model.failureLine == nil && model.firstDay == nil
            && model.isOnline && !model.isWriting && !model.playerShown
    }

    private struct LookIdentity: Equatable {
        let token: Int
        let briefID: String?
        let shown: Bool
    }

    // MARK: - The brief

    /// Change 50: the brief card's room below it, the same on the first day as on any day.
    static let briefBottomPadding = RDimension.space3
    /// Change 50: the brief draws above the thread, so the thread's top never cuts its shadow.
    static let briefLayer: Double = 1

    @ViewBuilder
    private var briefCard: some View {
        if let firstDay = model.firstDay {
            // ON-13 1FJK-0: the ready first episode in the brief's place (the one player on first home; the welcome is in the card)
            // F299: only while there is no mini player; never the episode twice
            if NowPlayingSurface.firstEpisodeCardShows(miniPlayer: miniPlayerShows) {
                firstEpisodeCard(firstDay)
            }
        } else if let card = model.briefCard, model.briefSlot != .none {
            Group {
                switch model.briefSlot {
                case .resume:
                    let mini = model.briefMini
                    RMiniPlayer(
                        title: mini.title, subline: mini.subline, artwork: RArtworkRecipes.morning,
                        phase: mini.phase, progress: mini.progress,
                        open: { Task { await model.open() } },
                        well: { Task { await model.play() } }
                    )
                    .overlay { BriefMiniGeometry() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(mini.spoken)
                    .accessibilityHint("double-tap to open")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { Task { await model.open() } }
                    .accessibilityAction(named: mini.phase.wellLabel) { Task { await model.play() } }
                case let .card(docked):
                    RBriefCard(
                        date: card.date,
                        length: card.length,
                        headline: card.headline,
                        subline: card.subline,
                        state: card.state,
                        collapsed: docked,
                        play: { Task { await model.play() } },
                        open: { Task { await model.open() } },
                        retry: { Task { await model.load() } }
                    )
                case .none:
                    // F274: never drawn (the slot steps out above): the bottom mini player is the one now-playing surface
                    EmptyView()
                }
            }
            .environment(\.briefShapeNamespace, briefGeometry)
            .transition(.opacity) // motion-ok: scope requires one slot animation below, including the Reduce Motion crossfade
            .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.snappy, value: model.briefSlot)
            .padding(.horizontal, margin)
            .padding(.top, REdgeAnchor.firstRowRest) // F556: the one resting line on every tab page
            .padding(.bottom, RDimension.space3)
            .accessibilityIdentifier("journal.brief")
        }
    }

    /// ON-13 1FJK-0: "your first episode is ready", in the brief's place.
    private func firstEpisodeCard(_ firstDay: FirstDay) -> some View {
        RBriefCard(
            date: "",
            headline: FirstDay.cardTitle,
            state: .firstEpisodeReady(line: firstDay.cardLine, celebrate: firstDay.celebrate),
            play: firstDay.play
        )
        .padding(.horizontal, margin)
        .padding(.top, REdgeAnchor.firstRowRest) // F556: the one resting line on every tab page
        // change 50 (F155): room for the card's shadow, drawn above the thread so nothing cuts it
        .padding(.bottom, Self.briefBottomPadding)
        .zIndex(Self.briefLayer)
        .accessibilityIdentifier("journal.brief")
    }

    // MARK: - The thread

    /// F258: the thread is never cut. Rows run on under the title and the brief above it, and under the box
    /// and the tabs below it, where the app's page edges (F241) soften them; the box and the brief float over.
    static func threadViewport(@ViewBuilder content: () -> some View) -> some View {
        content()
    }

    private func thread(_ items: [JournalViewModel.Item]) -> some View {
        Self.threadViewport {
            threadScroll(items)
                // the last row rests above the box; the thread itself runs on behind it
                // F308: and above the mini-player, which rests on the box
                .safeAreaPadding(.bottom, composerHeight + miniPlayerRoom)
        }
        // F297 (founder, 16 Nov: "dont remove tell us something new, just have it closer to the message area"): on
        // an empty first day the pointer stands just above the box (and the mini-player resting on it)
        .overlay(alignment: .bottom) {
            if Self.pointerAtTheBox(
                rows: items.count, failed: model.failureLine != nil, loading: model.isLoading,
                firstDay: model.firstDay != nil, long: recapIsLong
            ) {
                FirstDayPointer(typing: Self.pointerSteps(aside: model.composing, draft: model.draft))
                    .padding(.horizontal, margin)
                    .padding(.bottom, composerHeight + miniPlayerRoom + FirstDayPointer.restGap)
                    .accessibilityHidden(model.isWriting)
            }
        }
    }

    private func threadScroll(_ items: [JournalViewModel.Item]) -> some View {
        ScrollView {
            RLoading(isLoading: model.isLoading, slot: "journal.thread") {
                threadContent(items)
            } skeleton: {
                threadSkeleton
            }
            .padding(.horizontal, margin)
            .padding(.top, REdgeAnchor.firstRowRest) // F556: the one resting line on every tab page
            .padding(.bottom, RDimension.space6)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { threadHeight = $0 }
            // F545 (founder, 3 Dec: "the text is in the middle of the screen. It should be at the top."):
            // a short thread hangs from the top, under the bar, and writes downward into the empty page;
            // a long thread still opens at its end (the scroll anchors below)
            .frame(minHeight: threadRoom, alignment: .top)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
        } action: { _, room in
            threadRoom = Swift.max(0, room)
        }
        .onChange(of: threadHeight < threadRoom, initial: true) { _, fits in model.threadFits = fits }
        .modifier(LongThreadOpening(loaded: !model.isLoading, end: Self.lazyThreadEnd(items)))
        // not for alignment: that would pin a short thread to the bottom, past the rest margin
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollPosition($threadPosition)
        // a journal you completed comes to rest at the end of the thread, clear of the soft edge,
        // once the keyboard has gone (its leaving resizes the thread and would undo this)
        .task(id: model.arrival) {
            guard model.arrival != nil else { return }
            try? await Task.sleep(for: .seconds(RNumber.motionSpringSheetResponse))
            guard !Task.isCancelled else { return }
            withAnimation(RMotion.gated(RMotion.settle, reduceMotion: reduceMotion)) {
                threadPosition.scrollTo(edge: .bottom)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // the brief docking, rising or handing over to the bottom mini player (F274) changes the thread's own
        // height, which the anchor above doesn't follow: a thread resting at its end stays at its end (f193)
        .onChange(of: model.briefSlot) {
            guard model.scrollSteps <= 1 else { return }
            threadPosition.scrollTo(edge: .bottom)
        }
        // the distance to the bottom anchor, in 8pt steps, so scrolling never re-renders per frame
        .onScrollGeometryChange(for: Int.self) { geometry in
            // at rest the thread sits on its bottom anchor; the measured viewport
            // already ends above the composer, so its height is not added again
            let distance = geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height
            return Swift.max(0, Int((distance / RDimension.space2).rounded(.down)))
        } action: { _, steps in
            model.scrollSteps = steps
            withAnimation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.snappy) {
                model.collapsed = JournalViewModel.collapsed(distanceToBottom: CGFloat(steps) * RDimension.space2)
            }
        }
        // F258: the same page edges as every other page (F241): the top always on, strongest at the status bar and clear under
        // the title (HD edge B: milk glass, the journal's own); the bottom the shell's tab edge, behind the box and the tabs (the
        // box floats over it, change 7). rPageEdges, not `.tabEdge`: the bottom is anchored to the screen's foot in the shell and
        // out of it (JR-1 alone), so no band stops short with a hard top line and no row shows sharp below the box (16 Nov)
        .rPageEdges(top: .milk)
        .accessibilityIdentifier("journal.thread")
    }

    @ViewBuilder
    private func threadContent(_ items: [JournalViewModel.Item]) -> some View {
        if let line = model.failureLine {
            RErrorState(message: line) {
                Task { await model.load() }
            }
            .accessibilityIdentifier("journal.error")
        } else if let firstDay = model.firstDay {
            // ON-13 1FIZ-0: the recap at the bottom of the first day, today's entries after it (FH-Q4 A)
            VStack(spacing: RDimension.space5) {
                // F331: the card makes its entrance once, on the hand-off from the first run
                SetupRecapCard(name: firstDay.recap.name, learned: firstDay.learned, openYou: firstDay.openYou, arrives: firstDay.celebrate)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { recapHeight = $0 }
                threadItems(items)
                // change 50 (F155): the dotted arrow down to the box. Once the day has rows it follows the last
                // one, which rests at the box; on an empty day it stands at the box itself (F297, `thread`)
                if !recapIsLong, !Self.pointerAtTheBox(rows: items.count, failed: false, loading: false) {
                    FirstDayPointer(typing: Self.pointerSteps(aside: model.composing, draft: model.draft))
                }
            }
        } else if items.isEmpty, let welcome = model.welcome {
            // F658: never an empty state: the onboarding's welcome card, with what Retro notices or a question
            SetupRecapCard(
                name: welcome.name, learned: welcome.learned, openYou: welcome.openYou,
                header: welcome.header, line: welcome.line
            )
            .accessibilityIdentifier("journal.welcome")
        } else if items.isEmpty {
            REmptyLine(line: "nothing yet. write anything.", subline: "your journals show up here, by day", symbol: RTab.journal.symbol, look: .orb)
                .accessibilityIdentifier("journal.empty")
        } else {
            threadItems(items)
        }
    }

    private var recapIsLong: Bool {
        Self.recapIsLong(card: recapHeight, room: threadRoom)
    }

    /// Lazy: a long day's entries (each measuring itself to fold) lay out only as they scroll in.
    /// A day this long lays its rows out lazily (each measuring itself to fold); a usual day lays them all out
    /// at once, so the thread's first height is exact and it opens at its end (f193: a lazy first estimate
    /// with a topic line in it opened the thread scrolled past its end).
    static let lazyThreadFrom = 60 // literal-ok: rows, far past a usual day

    @ViewBuilder
    private func threadItems(_ items: [JournalViewModel.Item]) -> some View {
        // F159 pick 5: the earlier topic steps back behind the thread's last "new topic" line
        let earlier = JournalViewModel.earlierTopic(items)
        // the line rides on the entry it opens, in one row with it
        let opens = JournalViewModel.opensTopic(items)
        // F570: after the lock the lines settle in newest first, so each row knows how far it is from the newest
        let rows = Array(items.filter { !$0.isTopicBreak && !guessVisit.gone($0) }.enumerated())
        let newest = rows.count - 1
        if rows.count >= Self.lazyThreadFrom {
            LazyVStack(spacing: RDimension.space8) {
                ForEach(rows, id: \.element.id) { index, row in
                    threadRow(row, opens: opens, earlier: earlier).rLockArrival(.line(fromNewest: newest - index))
                        .rGuessLeaves(JournalGuessVisit.holdsOne(row), reduceMotion: reduceMotion) // O1 A / B: folds or is thrown
                }
            }
        } else {
            VStack(spacing: RDimension.space8) {
                ForEach(rows, id: \.element.id) { index, row in
                    threadRow(row, opens: opens, earlier: earlier).rLockArrival(.line(fromNewest: newest - index))
                        .rGuessLeaves(JournalGuessVisit.holdsOne(row), reduceMotion: reduceMotion) // O1 A / B: folds or is thrown
                }
            }
        }
    }

    private func threadRow(_ item: JournalViewModel.Item, opens: Set<String>, earlier: Set<String>) -> some View {
        VStack(spacing: RDimension.space8) {
            if opens.contains(item.id) {
                JournalTopicBreak()
                    .transition(.rBlurReplace(reduceMotion: reduceMotion))
            }
            threadItem(item)
                .opacity(earlier.contains(item.id) ? RNumber.opacityPending : 1)
        }
    }

    @ViewBuilder
    private func threadItem(_ item: JournalViewModel.Item) -> some View {
        switch item {
        case .topicBreak:
            EmptyView()
        case let .retro(_, text):
            // change 5 (F85): Retro's words plain on the page, no bubble
            RRetroLine(lines: [.init(id: item.id, text: text)])
                .accessibilityIdentifier("journal.retro")
        case .thinking:
            // 5b (24b): Retro is still writing; three quiet dots breathe where the reply will appear, then it lands
            RPendingDots()
                .foregroundStyle(RColor.textLabel)
                .frame(maxWidth: .infinity, minHeight: RDimension.sizeIconDefault, alignment: .leading)
                .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
                .accessibilityElement()
                .accessibilityLabel("retrospect is writing")
                .accessibilityIdentifier("journal.retroThinking")
        case let .mine(entry):
            JournalEntryRow(entry: entry, model: model)
                // 5b: what you just sent arrives with the send motion; anything else comes to rest as before (Set Down)
                .transition(
                    model.sendArriving(entry)
                        ? JournalSendMotion.current.transition(rise: composerHeight + Self.composerBottomPadding, reduceMotion: reduceMotion)
                        : .rSetDown(reduceMotion: reduceMotion)
                )
        case let .guess(guess):
            JournalGuess(guess: guess, model: model, visit: $guessVisit) // O1: today's card, or the one shared card
        }
    }

    /// The thread's shape while it loads: a stamp, and your words under it.
    private var threadSkeleton: some View {
        VStack(alignment: .leading, spacing: RDimension.space6) {
            RSkeleton(bars: [RDimension.layoutControlsWidth - RDimension.space8])
                .frame(maxWidth: RDimension.layoutControlsWidth - RDimension.space8)
            RSkeleton(bars: [nil, RDimension.layoutControlsWidth - RDimension.space12])
            RSkeleton(bars: [RDimension.layoutControlsWidth - RDimension.space16])
                .frame(maxWidth: RDimension.layoutControlsWidth - RDimension.space16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("journal.skeleton")
    }

    // MARK: - JR-2

    /// JR-2 over today's brief and the one player, as the shell's route sheet draws it (`BriefRouteSheet`).
    @ViewBuilder private var briefSheet: some View {
        if let sheet = model.briefSheet {
            BriefSheet(model: sheet)
                .rMenuHost()
        }
    }

    // MARK: - The composer

    private func composer(rows: Int) -> some View {
        RVoiceComposer(mode: $model.composerMode, text: $model.draft, voice: model.voice) { text in
            Task { await model.send(text) }
        }
        // F658: the welcome card's day asks in the box too, one prompt after another
        .typingPrompts(Self.boxPrompts(firstDay: model.firstDay != nil || model.welcome != nil, long: model.firstDay == nil || recapIsLong, rows: rows))
        .reportsFocus { model.boxFocused = $0 } // F541: the title follows the box's own focus
        // change 5 (F85): a message box, what you type is sent; the bar keeps its own height until it is the page
        .fixedSize(horizontal: false, vertical: !model.isWriting)
        .padding(.horizontal, model.isWriting ? RDimension.space0 : margin)
        .padding(.bottom, model.isWriting ? RDimension.space0 : Self.composerBottomPadding)
        .rAnimation(RMotion.sheet, value: model.isWriting)
        .accessibilityIdentifier("journal.composer")
    }
}
