//
//  V4SessionPage.swift
//  Retro Demo (DEBUG only): one session's page, v4 (F655): an article about his life, read to him like a podcast.
//  The picture on the first-row line, the title, "Here's what's going on.", chapters with their marker prints and
//  framed figures with the wash under them; the sentence being read is washed and the page follows the voice.
//  Under the article, the thread: his words on the right, Retro's paragraphs, a print between two of them.
//  The bar rests at the foot: the session pill, pause, stop. An earlier session offers "carry on from here".
//  76 A / N24 (`-DemoContainer A`, V4Container.swift): the written piece carries its cards, what Retro writes while
//  they talk is a new chapter at its end, and the conversation is one folded line, "how this was made · N turns".
//
#if DEBUG
import SwiftUI

struct V4SessionPage: View {
    let run: V4Run
    /// Start the moment the page opens (the ready session: Retro reads it to him).
    var startWith: V4.Way?
    /// C3 A: the page is lifted under the finger: its buttons and foot fade, and it stops scrolling.
    var lifted = false
    /// C3 A: whether the page is at its top (a drag down there closes; mid-scroll it scrolls).
    var atTop: Binding<Bool>?
    let close: () -> Void

    @State private var keyAsked: V4.Way?
    @State private var lastDrag = Date.distantPast
    @State private var jotting = false
    @State private var pageHeight: CGFloat = 0
    /// Where each paragraph of the article sits in the visible scroll view (kept out of the view's state: it changes on every frame of a scroll).
    @State private var frames = V4Frames()
    // S4 A: the blank journal's page. What he is typing, word by word wet or inked; what he says, as it arrives
    @State private var ledger = V4InkLedger()
    @State private var lastKey: TimeInterval = 0
    @State private var spoken: [String: V4InkLedger] = [:]
    /// His sent words: the wash has formed round them, then they have gone right (rule 16's two beats).
    @State private var washed: Set<String> = []
    @State private var slid: Set<String> = []
    /// The invitation has risen in (and is back after the page was emptied).
    @State private var inviteShown = false
    /// Rule 16: the blank page follows its end only once the last line would pass under the bar, so the gather and
    /// Retro's first lines never nudge his words. Both in screen points.
    @State private var blankBottom: CGFloat = 0
    @State private var footTop: CGFloat = .infinity
    /// 76 A / N24: the folded conversation at the end of the written piece is open.
    @State private var foldOpen = false
    /// 76 / N24: today's page, or the container (`-DemoContainer today|A`).
    private let container = V4Container.current
    /// Journal A / N24: when Retro writes on a new journal's page (`-DemoJournalWrite today|A`).
    private let journalWrite = V4JournalWrite.current
    @Environment(\.v4KeyboardHeight) private var keyboardHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(run: V4Run, startWith: V4.Way? = nil, lifted: Bool = false, atTop: Binding<Bool>? = nil, close: @escaping () -> Void) {
        self.run = run
        self.startWith = startWith
        self.lifted = lifted
        self.atTop = atTop
        self.close = close
    }

    private var session: V4Session? { run.session }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space0) {
                    if let session {
                        header(session)
                        V4Article(session: session, readIndex: run.readIndex, frames: frames, container: container)
                            .padding(.top, V4Look.group)
                        afterArticle(session)
                        // N10 "one bar": the ways back in wait at the end of the page, labelled
                        if V4FootLook.current == .one, !run.isRunning {
                            endActions
                                .padding(.top, V4Look.section)
                                .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
                        }
                    } else {
                        // S4 A: blank. No title, date, buttons or first line; his words start on the first line
                        blankThread
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { blankBottom = $0 }
                    }
                    Color.clear.frame(height: V4Look.threadEnd).id("end")
                }
                .overlay(alignment: .topLeading) {
                    if session == nil {
                        V4Invitation(state: inviteState, shown: inviteShown)
                            .animation(reduceMotion ? nil : RMotion.standard(V4Look.inviteOut), value: inviteState)
                            .padding(.top, V4Look.item)
                    }
                }
                .padding(.horizontal, V4Look.gutter)
                // the first line at 118: his words and the bubble they become both sit an item inside their row
                .padding(.top, session == nil ? V4Look.freshTop - V4Look.item : V4Look.pageTop)
                // S1 A: the empty paper takes a touch too (a touch anywhere keeps a quiet session going)
                .frame(maxWidth: .infinity, minHeight: pageHeight, alignment: .topLeading)
                .contentShape(Rectangle())
                // S4 A: the blank page is where he writes, so a touch on it puts the caret there
                .onTapGesture {
                    if session == nil, run.isRunning, !run.typing { run.focusRequests += 1 }
                    if run.quietEndsAt != nil || run.settled { run.keepGoing() }
                }
            }
            .scrollIndicators(.hidden)
            // T1 A: a scroll lowers the keyboard with the finger, and with it the field becomes the pill again
            .scrollDismissesKeyboard(.interactively)
            .scrollDisabled(lifted)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { _, top in
                atTop?.wrappedValue = top
            }
            .ignoresSafeArea(edges: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { frames.viewport = $0; pageHeight = $0 }
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                lastDrag = Date()
                // S1 A, B6: a scroll is a touch too, so it keeps a quiet session going
                if run.quietEndsAt != nil || run.settled { run.keepGoing() }
            })
            // tapping out of the field lowers the keyboard from that frame
            .simultaneousGesture(TapGesture().onEnded {
                if session == nil, run.isRunning {
                    // S4 A: the blank page is where he writes: a touch puts the caret there, and never lowers it
                } else if run.typing || jotting { Self.lowerKeyboard() }
                // S1 A: a touch keeps a quiet session going
                if run.quietEndsAt != nil || run.settled { run.keepGoing() }
            })
            .onChange(of: run.readIndex) { _, index in
                guard let index, let session, Date().timeIntervalSince(lastDrag) > 4 else { return }
                let target = V4Article.paragraphID(for: index, in: session)
                // the page follows the voice once the line being read is past 55% of the screen
                guard let frame = frames.byID[target], frame.midY > frames.viewport * 0.55 || frame.minY < 0 else { return }
                withAnimation(reduceMotion ? nil : RMotion.standard(V4Look.readFollow)) { proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            }
            // the keyboard coming up keeps the thread's end in view above the field
            .onChange(of: run.typing || jotting) { _, now in
                guard now, follows else { return }
                // P1: no curve of its own; the scroll rides the keyboard's own transaction
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: run.turns.count) { _, _ in
                guard Date().timeIntervalSince(lastDrag) > 4, follows else { return }
                withAnimation(reduceMotion ? nil : RMotion.standard(V4Look.threadFollow)) { followEnd(proxy) }
            }
            .onChange(of: run.turns.filter(\.showShown).count) { _, _ in
                guard Date().timeIntervalSince(lastDrag) > 4, follows else { return }
                withAnimation(reduceMotion ? nil : RMotion.standard(V4Look.threadFollow)) { followEnd(proxy) }
            }
            .onChange(of: run.turns.last?.paragraphs) { _, _ in
                guard !run.reading, Date().timeIntervalSince(lastDrag) > 4, follows else { return }
                followEnd(proxy)
            }
        }
        .background(V4Look.canvas.ignoresSafeArea())
        // C3 A: the page's buttons fade as it lifts (140 ms) and come back if it's put down
        .overlay(alignment: .top) {
            // S4 A: the blank journal has no buttons; it closes by a drag, by stop, or VoiceOver's close
            if session != nil {
                top.opacity(lifted ? 0 : 1).animation(RMotion.standard(RNumber.motionDurationFast), value: lifted)
            }
        }
        .overlay {
            // the paper rises under the bar, so the words fade before they reach it
            VStack(spacing: RDimension.space0) {
                Spacer(minLength: 0)
                // N10: in the new feet the paper is solid by the bar's top edge, so no line shows under or beside it
                LinearGradient(stops: V4FootLook.current == .today
                    ? [.init(color: V4Look.canvas.opacity(0), location: 0), .init(color: V4Look.canvas.opacity(0.92), location: 0.55), .init(color: V4Look.canvas, location: 1)]
                    : [.init(color: V4Look.canvas.opacity(0), location: 0), .init(color: V4Look.canvas, location: V4FootLook.current == .chips && !run.isRunning ? V4Look.footSolidChips : V4Look.footSolid)],
                    startPoint: .top, endPoint: .bottom)
                    .frame(height: run.isRunning || !(V4FootLook.current == .today || V4FootLook.current == .chips) ? V4Look.footFadeLive : V4Look.footFadeRest)
            }
            // T1 A: the paper rides the keyboard with the bar, so words never show under the field (N23 `host`: the
            // keyboard is the host's own lift now, which this paper would run under, so it stands on it)
            .padding(.bottom, keyboardHeight)
            .ignoresSafeArea(.container)
            .allowsHitTesting(false)
        }
        .overlay {
            if V4BarMove.current == .host {
                // N23: the bar rides the keyboard as one piece. Laid out once, on the screen's own floor, and moved by
                // an offset (a move of the whole, never a new layout), so the wells' faces, their shadows and the
                // quiet ring can't leave their glyphs behind
                Color.clear
                    .overlay(alignment: .bottom) {
                        footLaidOut
                            .padding(.bottom, Self.homeInset)
                            .offset(y: -max(keyboardHeight - Self.homeInset, 0))
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
            } else {
                footLaidOut.frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .sheet(item: $keyAsked) { way in
            V4KeySheet { usePreview in
                keyAsked = nil
                run.start(way, preview: usePreview)
            }
            .presentationDetents([.height(380)])
        }
        .onAppear {
            if let startWith, !run.isRunning { begin(startWith) }
            // rule 2: the invitation rises in 80 ms after the page lands
            guard session == nil else { return }
            washed.formUnion(run.turns.map(\.id))
            slid.formUnion(run.turns.map(\.id))
            withAnimation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.standard(V4Look.inviteIn).delay(V4Look.pageLands + V4Look.inviteAfter)) {
                inviteShown = true
            }
        }
        .onChange(of: run.draft) { _, draft in
            guard session == nil else { return }
            let now = Date().timeIntervalSinceReferenceDate
            ledger.take(draft, at: now)
            lastKey = now
        }
        // rule 10: a 450 ms pause finishes the word he stopped on
        .task(id: lastKey) {
            guard lastKey > 0 else { return }
            try? await Task.sleep(for: .seconds(V4Look.wordPause))
            guard !Task.isCancelled else { return }
            ledger.finishAll(at: Date().timeIntervalSinceReferenceDate)
        }
        .onChange(of: run.turns) { _, turns in
            guard session == nil else { return }
            let now = Date().timeIntervalSinceReferenceDate
            for turn in turns where !turn.isRetro && !turn.written {
                // spoken words arrive whole, so each one inks as it lands
                var words = spoken[turn.id] ?? V4InkLedger()
                words.take((turn.paragraphs.first ?? "") + " ", at: now)
                spoken[turn.id] = words
            }
            gather()
        }
        .onChange(of: run.pill) { _, _ in if session == nil { gather() } }
        // rule 6: emptied, the invitation comes back after 1.2 s, at the focus level
        .task(id: blankPage) {
            guard session == nil else { return }
            guard blankPage else {
                // gone (rule 4) fades it on its own; once out of sight it is reset, so it can rise in again
                try? await Task.sleep(for: .seconds(V4Look.inviteOut))
                guard !Task.isCancelled else { return }
                TalkPage.instantly { inviteShown = false }
                return
            }
            guard run.isRunning || lastKey > 0 else { return }
            try? await Task.sleep(for: .seconds(V4Look.inviteBack))
            guard !Task.isCancelled, blankPage else { return }
            withAnimation(RMotion.standard(V4Look.inviteBackFade)) { inviteShown = true }
        }
        .accessibilityAction(.escape) { if session == nil { close() } }
        // a drag never closes the session while the keyboard is up (T1 standard 17)
        .interactiveDismissDisabled(run.typing || jotting)
        // one soft tap as his typed line lands in the thread (F504)
        .sensoryFeedback(RHaptic.sheetSnap, trigger: run.turns.filter { $0.written && !$0.isRetro }.count) { _, now in now > 0 }
        // S1 A: the quiet ring filled, so the stop button pressed itself: it ends the way stop does
        .onChange(of: run.endedQuiet) { _, now in
            if now { close() }
        }
        .sensoryFeedback(RHaptic.listenStop, trigger: run.endedQuiet) { _, now in now }
        // E1: the quiet stop is said aloud when it starts, and "keep going" is an action on the page (VoiceOver's
        // touch moves focus instead of tapping, so it can't use the touch that keeps a quiet session going)
        .onChange(of: run.quietEndsAt != nil) { _, now in
            if now { AccessibilityNotification.Announcement("quiet for a while. saving this in a moment").post() }
        }
        .accessibilityAction(named: "keep going") { if run.quietEndsAt != nil || run.settled { run.keepGoing() } }
    }

    /// The page follows what is new. Today that is the thread's end. 76 A (S10): the end of what Retro has written,
    /// kept above the bar (and above the keys when they are up) with room for the fold's line under it, so the
    /// count's tick is seen when his own words go into the fold.
    private func followEnd(_ proxy: ScrollViewProxy) {
        guard container == .cards, session != nil, pageHeight > 0 else {
            proxy.scrollTo("end", anchor: .bottom)
            return
        }
        let clear = footTop.isFinite ? (footTop - V4Look.section - V4Look.foldRow - V4Look.group) / pageHeight : V4Look.liveLine
        proxy.scrollTo("liveEnd", anchor: UnitPoint(x: UnitPoint.center.x, y: min(V4Look.liveLine, max(clear, 0))))
    }

    static func lowerKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func begin(_ way: V4.Way) {
        if DemoKeyStore.hasKey || DemoVoiceMock.isOn {
            run.start(way)
        } else {
            keyAsked = way
        }
    }

    // MARK: The head of the page

    private func header(_ session: V4Session) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            Group {
                if let lead = session.lead {
                    V4Picture(scene: lead.scene, playing: lead.clip != nil && run.pill == .retro)
                        .overlay(alignment: .bottomTrailing) {
                            // N27: in 76 A the badge says where the picture is from, as every card does
                            if lead.clip != nil || (V4Corner.one && lead.place != nil) {
                                V4ClipBadge(length: lead.clip, place: V4Corner.one ? lead.place : nil).padding(V4Look.item)
                            }
                        }
                } else {
                    GeometryReader { proxy in
                        RArtwork(recipe: V4Look.art(session.art), width: proxy.size.width, height: proxy.size.height, cornerRadius: V4Look.tileRadius)
                    }
                }
            }
            .frame(height: V4Look.pageHero)
            .clipShape(RShape.rect(V4Look.tileRadius))
            Text(session.title)
                .font(V4Look.ink(30))
                .lineSpacing(V4Look.inkSpacing(30, 34.5))
                .tracking(-0.3)
                .foregroundStyle(V4Look.text)
                .frame(maxWidth: V4Look.ledeMeasure, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, V4Look.group)
            meta(session)
                .padding(.top, V4Look.pair)
        }
    }

    private func meta(_ session: V4Session) -> some View {
        HStack(spacing: V4Look.pair) {
            if run.isRunning, !session.isNew {
                Circle().fill(V4Look.accent).frame(width: V4Look.newDotSize, height: V4Look.newDotSize)
            }
            Text(session.meta)
        }
        .font(V4Look.geist(12))
        .foregroundStyle(V4Look.label)
    }

    // MARK: S4 A, the blank journal

    /// One row of the blank journal: Retro's reply, his words still on the page, or his words gathered into a bubble.
    private enum Row: Identifiable {
        case retro(V4Run.Turn)
        case writing(id: String, ledger: V4InkLedger, caret: Bool)
        case his(V4Run.Turn)

        var id: String {
            switch self {
            case let .retro(turn), let .his(turn): turn.id
            case let .writing(id, _, _): id
            }
        }

        var isRetro: Bool { if case .retro = self { true } else { false } }
    }

    /// Journal A / N24: where each of Retro's replies comes in his replies, 0 the first.
    private var replyOrder: [String: Int] {
        Dictionary(uniqueKeysWithValues: run.turns.filter(\.isRetro).enumerated().map { ($0.element.id, $0.offset) })
    }

    /// Nothing of his and nothing of Retro's on the page: the invitation's page.
    /// An earlier session always keeps its end in view; the blank page only once its words reach the bar.
    private var follows: Bool { session != nil || blankBottom + V4Look.group > footTop }

    private var blankPage: Bool { run.turns.isEmpty && run.draft.isEmpty }

    private var inviteState: V4Invitation.State {
        blankPage ? (run.typing ? .focused : .rest) : .gone
    }

    /// A spoken turn of his is still being said while it is the last one and Retro is listening (rule 3a).
    private func stillSaying(_ turn: V4Run.Turn) -> Bool {
        !turn.isRetro && !turn.written && turn.id == run.turns.last?.id && run.pill == .listening
    }

    private var rows: [Row] {
        let order = replyOrder
        var rows: [Row] = run.turns.compactMap { turn -> Row? in
            if turn.isRetro {
                // journal A / N24: a reply after the first is not written on the page. It goes to the thread as a
                // whole line, so a written answer waits for its last burst before it is drawn
                if !journalWrite.onPage(reply: order[turn.id] ?? 0), run.isWriting(turn.id) { return nil }
                return .retro(turn)
            }
            if stillSaying(turn) { return .writing(id: turn.id, ledger: spoken[turn.id] ?? V4InkLedger(), caret: false) }
            return .his(turn)
        }
        // what he is typing sits where his next line goes, as the row it will become (one object, F506)
        if run.typing || !run.draft.isEmpty {
            rows.append(.writing(id: run.nextTypedID, ledger: ledger, caret: run.typing))
        }
        return rows
    }

    private var blankThread: some View {
        let rows = rows
        let order = replyOrder
        return VStack(alignment: .leading, spacing: RDimension.space0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                Group {
                    switch row {
                    case let .retro(turn):
                        let reply = order[turn.id] ?? 0
                        if journalWrite.onPage(reply: reply) {
                            // journal A / N24: only Retro's first reply is written onto the page, and it always inks
                            // in; today every reply is drawn here and only a typed one inks
                            V4RetroReply(paragraphs: turn.paragraphs, show: turn.show, showShown: turn.showShown,
                                         wet: journalWrite.inks(reply: reply, written: turn.written))
                        } else {
                            // journal A / N24: later replies go to the thread as usual: a line that arrives whole
                            V4RetroReply(paragraphs: turn.paragraphs, show: turn.show, showShown: turn.showShown)
                                .modifier(V4ThreadLands())
                        }
                    case let .writing(_, ledger, caret):
                        V4PageWords(ledger: ledger, caret: caret, lastKey: lastKey)
                    case let .his(turn):
                        V4GatheredWords(text: turn.paragraphs.first ?? "", washed: washed.contains(turn.id), slid: slid.contains(turn.id))
                    }
                }
                // rule 18: the next line waits a group gap under Retro's reply; Retro answers an item under him
                .padding(.top, index == .zero ? RDimension.space0 : (row.isRetro ? V4Look.item : V4Look.group))
            }
        }
    }

    /// Rule 16: his words that are done (sent, or said and answered) gather: the wash forms round them where they are
    /// in 140 ms, then the bubble goes to the right edge on the sheet spring. Reduce Motion: both at once, no slide.
    private func gather() {
        let done = run.turns.filter { !$0.isRetro && !stillSaying($0) && !washed.contains($0.id) }.map(\.id)
        guard !done.isEmpty else { return }
        if reduceMotion {
            washed.formUnion(done)
            slid.formUnion(done)
            return
        }
        withAnimation(RMotion.standard(V4Look.gatherWash)) { washed.formUnion(done) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(V4Look.gatherWash))
            withAnimation(RMotion.sheet) { slid.formUnion(done) }
        }
    }

    // MARK: The thread under the article

    /// What follows the article. Today: the thread, a section below. 76 A / N24: what Retro writes while they talk as
    /// the next chapter of the written piece, then the conversation (his words too) as one folded line.
    @ViewBuilder private func afterArticle(_ session: V4Session) -> some View {
        if container == .cards {
            // 76 A: what Retro writes while they talk is the next chapter of the written piece, and
            // the conversation (his words too, N24) is one folded line after it
            liveWriting
            Color.clear.frame(height: RDimension.sizeBorderHairline).id("liveEnd")
            // a session nothing was said in yet has no conversation, so it has no fold to open
            let turns = V4Container.turns(past: session.conversation, live: run.turns)
            Group {
                if turns > 0 {
                    V4MadeFold(turns: turns, open: $foldOpen) { thread(folded: true) }
                        .padding(.top, V4Look.section)
                        .transition(.opacity.animation(RMotion.standard(V4Look.lineArrive)))
                }
            }
            .animation(reduceMotion ? nil : RMotion.standard(V4Look.lineArrive), value: turns > 0)
        } else {
            thread(folded: false)
                .padding(.top, V4Look.section)
        }
    }

    /// `folded` (76 A / N24): the thread is the conversation under "how this was made". Its turns arrive 55 ms apart
    /// when the fold opens (Whoosh, S11), and it holds words only: a card Retro named is in the written piece.
    @ViewBuilder private func thread(folded: Bool) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            let past = session?.conversation ?? []
            ForEach(Array(past.enumerated()), id: \.offset) { index, turn in
                let previousIsHim = index > 0 && !past[index - 1].0
                let isRetro = turn.0
                Group {
                    if isRetro {
                        V4RetroReply(paragraphs: turn.1, show: nil, showShown: false)
                    } else {
                        V4HisWords(text: turn.1.joined(separator: " "))
                    }
                }
                .padding(.top, index == .zero ? RDimension.space0 : (isRetro && previousIsHim ? V4Look.item : V4Look.group))
                .v4FoldArrives(folded, open: foldOpen, order: index)
            }
            ForEach(Array(run.turns.enumerated()), id: \.element.id) { index, turn in
                let previousIsHim = index > 0 ? !run.turns[index - 1].isRetro : (past.last.map { !$0.0 } ?? false)
                let first = index == 0 && past.isEmpty
                Group {
                    if turn.isRetro {
                        V4RetroReply(paragraphs: turn.paragraphs, show: folded ? nil : turn.show, showShown: !folded && turn.showShown, wet: turn.written)
                    } else {
                        V4HisWords(text: turn.paragraphs.first ?? "")
                    }
                }
                .padding(.top, first ? RDimension.space0 : (turn.isRetro && previousIsHim ? V4Look.item : V4Look.group))
                .v4FoldArrives(folded, open: foldOpen, order: past.count + index)
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(reduceMotion ? nil : RMotion.standard(V4Look.lineArrive), value: run.turns.count)
    }

    /// 76 A (S6 to S9): the chapter Retro writes while they talk, a group under the last chapter. Nothing is drawn
    /// until he has written something; his own words are only under the fold (N24).
    @ViewBuilder private var liveWriting: some View {
        let written = V4Container.written(run.turns)
        if !written.isEmpty {
            V4LiveWriting(turns: written, running: run.isRunning, heading: session?.liveHeading, fresh: freshReply(written))
                .padding(.top, V4Look.group)
        }
    }

    /// The reply that keeps the wash: Retro's newest while he is saying it, or while a written answer still grows.
    private func freshReply(_ written: [V4Run.Turn]) -> String? {
        guard let last = written.last, last.id == run.turns.last?.id else { return nil }
        if run.isWriting(last.id) { return last.id }
        return run.pill == .retro && !run.reading ? last.id : nil
    }

    // MARK: The top: paper fading out, the grid (closes) and more

    private var top: some View {
        ZStack(alignment: .top) {
            LinearGradient(stops: [.init(color: V4Look.canvas, location: 0), .init(color: V4Look.canvas, location: 84 / 124), .init(color: V4Look.canvas.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: V4Look.topFade)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            HStack {
                Button(action: close) {
                    V4Well(size: V4Look.topWell) { Image(systemName: "square.grid.2x2").font(V4Look.symbol(14, .medium)) }
                }
                .accessibilityLabel("close")
                Spacer()
                Menu {
                    if let label = run.engineLabel { Text("voice: \(label)") }
                    if let notice = run.notice { Text(notice) }
                    Button("forget the openai key", systemImage: "key.slash", role: .destructive) { DemoKeyStore.forget() }
                } label: {
                    V4Well(size: V4Look.topWell) { Image(systemName: "ellipsis").font(V4Look.symbol(14, .semibold)) }
                }
                .accessibilityLabel("more")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, V4Look.tileInset)
            .padding(.top, V4Look.inside)
        }
    }

    // MARK: The foot: the bar, and the way back into an earlier session

    private var footLaidOut: some View {
        foot.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { footTop = $0 }
            .opacity(lifted ? 0 : 1).animation(RMotion.standard(RNumber.motionDurationFast), value: lifted)
    }

    /// The home bar's inset (the host runs edge to edge, so it's read from the window).
    private static var homeInset: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
    }

    @ViewBuilder private var foot: some View {
        VStack(spacing: V4Look.pair) {
            if run.quietEndsAt != nil {
                Text("quiet for a while · saving this")
                    .font(V4Look.geist(12))
                    .foregroundStyle(V4Look.label)
                    .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
            }
            if let notice = run.notice, !run.isRunning, !run.endedQuiet {
                Text(notice)
                    .font(V4Look.geist(12))
                    .foregroundStyle(V4Look.label)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, V4Look.gutter)
            }
            if run.isRunning {
                V4SessionBar(run: run, title: session?.title ?? "new journal", onPage: session == nil) {
                    // N23: stop with the keys up lowers them first, before the foot swaps the bar for the compose bar
                    if run.typing { Self.lowerKeyboard() }
                    run.stop()
                    close()
                }
            } else {
                if session != nil, !jotting {
                    // the carry-on row steps aside while he types (140 ms)
                    Group {
                        if V4FootLook.current == .today {
                            carryOn
                        } else if V4FootLook.current.chipsInFoot {
                            HStack(spacing: V4Look.pair) {
                                actionChips
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
                }
                V4ComposeBar(placeholder: session == nil ? "new journal" : "add to this journal…", lit: "mic", jotting: $jotting,
                             writes: session == nil ? nil : { run.send($0) }) {
                    begin(session == nil ? .fresh : .talk)
                }
            }
        }
        .padding(.horizontal, V4Look.gutter)
        .padding(.top, V4FootLook.current == .floor ? V4Look.item : RDimension.space0)
        .padding(.bottom, V4Look.pair)
        .background(alignment: .top) {
            // N10 "floor": one solid floor under the whole foot, a hairline at its edge, down past the home bar
            if V4FootLook.current == .floor {
                V4Look.canvas
                    .overlay(alignment: .top) { V4Look.strokeOuter.frame(height: RDimension.sizeBorderHairline) }
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .animation(reduceMotion ? nil : RMotion.sheet, value: run.isRunning)
        .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationFast), value: jotting)
    }

    /// N10: "go over it" and "listen again", each with its word ("talk" is the lit mic in the bar).
    @ViewBuilder private var actionChips: some View {
        V4Chip(symbol: "list.bullet", label: "go over it") { begin(.goOver) }
        V4Chip(symbol: "arrow.counterclockwise", label: "listen again") { begin(.read) }
    }

    /// N10 "one bar": the end of the page, after the last line of the thread.
    private var endActions: some View {
        VStack(alignment: .leading, spacing: V4Look.pair) {
            Text("carry on from here")
                .font(V4Look.geist(12))
                .foregroundStyle(V4Look.label)
            HStack(spacing: V4Look.pair) { actionChips }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var carryOn: some View {
        HStack(spacing: V4Look.pair) {
            Text("carry on from here")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(V4Look.text)
            Spacer(minLength: 0)
            carryWell("list.bullet", "go over it") { begin(.goOver) }
            carryWell("arrow.counterclockwise", "listen again") { begin(.read) }
            carryWell("mic", "talk") { begin(.talk) }
        }
        .padding(.leading, V4Look.tileInset)
        .padding(.trailing, V4Look.pair)
        .frame(height: RDimension.sizeControlLarge)
        .rRaised(24)
    }

    private func carryWell(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(V4Look.symbol(13, .semibold))
                .foregroundStyle(V4Look.text)
                .frame(width: V4Look.miniWell, height: V4Look.miniWell)
                .background(V4Look.underlay, in: .circle)
        }
        .rPress(haptic: RHaptic.press)
        .accessibilityLabel(label)
    }
}

extension V4.Way: Identifiable {
    var id: Self { self }
}

// MARK: - The article

/// The page as an article (D2): the opening line in the larger serif, the lede, chapters 24 apart, each with its
/// time, its heading, a small print of its picture at the right, paragraphs 12 apart, and figures.
/// Paragraph frames in the visible scroll view, by id. A plain reference: writing it never redraws the page.
final class V4Frames {
    var byID: [String: CGRect] = [:]
    var viewport: CGFloat = 800
}

private extension View {
    func v4Track(_ id: String, in frames: V4Frames?) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { frames?.byID[id] = $0 }
    }

    /// 76 A (S11): a turn under the fold arrives when the fold opens, 55 ms after the one before it. Today's thread
    /// is not under a fold, so it is left exactly as it was.
    @ViewBuilder func v4FoldArrives(_ folded: Bool, open: Bool, order: Int) -> some View {
        if folded {
            modifier(V4Arrives(shown: open, order: order))
        } else {
            self
        }
    }
}

struct V4Article: View {
    let session: V4Session
    let readIndex: Int?
    var frames: V4Frames?
    /// 76 A / N24: the container. Each paragraph is followed by the cards it supports, a figure is a card of the
    /// same family, and the chapters lose their decorative marker prints (O-2304: cards are content, not ornament).
    var container = V4Container.today

    var body: some View {
        let layout = Self.layout(session)
        VStack(alignment: .leading, spacing: RDimension.space0) {
            V4Sentences(sentences: [V4.opening], start: 0, current: readIndex, size: 22, lineHeight: 28)
                .id("p0")
                .v4Track("p0", in: frames)
            V4Sentences(sentences: V4.sentences(session.lede), start: 1, current: readIndex)
                .id("p1")
                .v4Track("p1", in: frames)
                .padding(.top, V4Look.pair)
            ForEach(Array(session.chapters.enumerated()), id: \.offset) { index, chapter in
                chapterView(chapter, index: index, starts: layout[index])
                    .padding(.top, V4Look.group)
            }
        }
    }

    private func chapterView(_ chapter: V4Chapter, index: Int, starts: [Int?]) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            Text(chapter.at)
                .font(V4Look.geist(12, .medium))
                .tracking(0.2)
                .foregroundStyle(V4Look.label)
            Text(chapter.heading)
                .font(V4Look.ink(22))
                .lineSpacing(V4Look.inkSpacing(22, 26))
                .tracking(-0.2)
                .foregroundStyle(V4Look.text)
                .padding(.trailing, container == .cards ? RDimension.space0 : V4Look.markerRoom)
                .padding(.top, V4Look.pair)
            ForEach(Array(chapter.blocks.enumerated()), id: \.offset) { offset, block in
                let afterFigure = offset > 0 && Self.endsInCard(chapter, at: offset - 1, container: container)
                switch block {
                case let .paragraph(text):
                    let start = starts[offset] ?? 0
                    V4Sentences(sentences: V4.sentences(text), start: start, current: readIndex)
                        .id("p\(start)")
                        .v4Track("p\(start)", in: frames)
                        .padding(.top, offset == .zero ? V4Look.pair : (afterFigure ? V4Look.group : V4Look.item))
                case let .figure(media, caption):
                    if container == .cards {
                        // 76 A: a still or a clip is a card of the one family, after the paragraph before it
                        V4CardFace(card: V4Card(figure: media, caption: caption))
                            .padding(.top, V4Look.item)
                    } else {
                        V4Figure(media: media, caption: caption)
                            .padding(.top, V4Look.item)
                    }
                }
                if container == .cards {
                    // 76 A / N24 (S3): each card 12 under the paragraph it supports; what follows is 24 under it
                    ForEach(Array(V4Container.cards(after: offset, in: chapter).enumerated()), id: \.offset) { _, card in
                        V4CardFace(card: card)
                            .padding(.top, V4Look.item)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if container == .today {
                V4Print(small: true) { V4Picture(scene: chapter.marker) }
                    .frame(width: V4Look.marker, height: V4Look.marker)
                    .rotationEffect(.degrees(index % 2 == 1 ? 2 : -2))
                    .padding(.top, V4Look.optical)
            }
        }
    }

    /// Whether the block at `offset` ends in a figure or a card, so the paragraph after it sits a group below (S3).
    static func endsInCard(_ chapter: V4Chapter, at offset: Int, container: V4Container) -> Bool {
        if container == .cards, !V4Container.cards(after: offset, in: chapter).isEmpty { return true }
        if case .figure = chapter.blocks[offset] { return true }
        return false
    }

    /// For each chapter, each paragraph's first sentence number in the read text (nil for figures).
    static func layout(_ session: V4Session) -> [[Int?]] {
        var next = 1 + V4.sentences(session.lede).count
        return session.chapters.map { chapter in
            chapter.blocks.map { block in
                guard case let .paragraph(text) = block else { return nil }
                let start = next
                next += V4.sentences(text).count
                return start
            }
        }
    }

    /// The paragraph a sentence sits in, to scroll to.
    static func paragraphID(for sentence: Int, in session: V4Session) -> String {
        if sentence == 0 { return "p0" }
        var best = "p1"
        for starts in layout(session) {
            for start in starts.compactMap({ $0 }) where start <= sentence { best = "p\(start)" }
        }
        return best
    }
}

/// Sentences set in Hedvig, the one being read washed in pale blue.
struct V4Sentences: View {
    let sentences: [String]
    let start: Int
    let current: Int?
    var size: CGFloat = 17
    var lineHeight: CGFloat = 25

    var body: some View {
        Text(attributed)
            .font(V4Look.serif(size))
            .lineSpacing(V4Look.serifSpacing(size, lineHeight))
            .foregroundStyle(V4Look.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for (offset, sentence) in sentences.enumerated() {
            if offset > 0 { out += AttributedString(" ") }
            var part = AttributedString(sentence)
            if current == start + offset {
                part.backgroundColor = V4Look.reading
            }
            out += part
        }
        return out
    }
}

// MARK: - The thread

/// His words: right-aligned, a message going out, plain ink on the underlay.
struct V4HisWords: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Text(text.isEmpty ? " " : text)
                .font(.body)
                .lineSpacing(3)
                .tracking(-0.2)
                .foregroundStyle(V4Look.text)
                .padding(.vertical, V4Look.item)
                .padding(.horizontal, V4Look.tileInset)
                .background(V4Look.underlay, in: RShape.rect(V4Look.bubbleRadius))
                .overlay(RShape.rect(V4Look.bubbleRadius).stroke(V4Look.strokeOuter, lineWidth: RDimension.sizeBorderHairline))
                .frame(maxWidth: V4Look.bubbleMeasure, alignment: .trailing)
        }
    }
}

/// Retro's reply: essay paragraphs 12 apart; what it shows him sits after the first, the next paragraph 24 below it.
struct V4RetroReply: View {
    let paragraphs: [String]
    let show: V4Show?
    let showShown: Bool
    /// A written answer (T1 A): each burst of words fades in as it lands, over the ink bleed's 560 ms.
    var wet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, text in
                V4Sentences(sentences: [text], start: 0, current: nil)
                    .padding(.top, index == .zero ? RDimension.space0 : (show != nil && showShown ? V4Look.group : V4Look.item))
                    .opacity(index > 0 && show != nil && !showShown ? 0 : 1)
                if index == 0, let show, showShown {
                    V4ShowPrint(show: show)
                        .padding(.top, V4Look.item)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                }
            }
        }
        .animation(RMotion.standard(V4Look.lineArrive), value: showShown)
        .contentTransition(.opacity)
        .animation(wet && !reduceMotion ? RMotion.standard(V4Look.wetDry) : nil, value: paragraphs)
    }
}

/// What Retro shows (F636): one family of prints. Paper, a 6 frame, radius 10, the picture at 4 inside; the kind
/// in a 12 label, the title in 16 ink, Retro's why in 14. Play is a white well. Images and clips have the wash.
/// D1 (prints are the brightest thing in dark): the paper and where the words sit follow `-DemoPrint`
/// (`V4PrintLook`): today, A a dark mat, B dimmed paper, C a thin paper edge with the words on the page.
struct V4ShowPrint: View {
    let show: V4Show
    var asked = V4PrintLook.current
    @Environment(\.colorScheme) private var scheme
    /// N44: the look in this mode (E is bare in dark only)
    private var look: V4PrintLook { asked.resolved(dark: scheme == .dark) }

    private var dark: Bool { scheme == .dark }
    private var picture: Bool { show.kind == .image || show.kind == .clip }
    private var onPage: Bool { look.wordsOnPage(show) }
    private var ink: V4PrintLook.Words { look.words(dark: dark, onPage: onPage) }

    var body: some View {
        if onPage { pagePrint } else { paperPrint }
    }

    /// Today, D1 A and D1 B: the words on the paper, under or beside the picture.
    private var paperPrint: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            if picture, let scene = show.scene {
                V4Picture(scene: scene)
                    .frame(height: V4Look.figurePanel)
                    // N25: concentric with the card it is inset in (76 A)
                    .clipShape(RShape.rect(V4Corner.inner(V4Look.printRadius, inset: V4Look.inside + V4Look.optical)))
                    .overlay { if show.kind == .clip { well(onPicture: true) } }
                    .padding([.top, .horizontal], V4Look.inside + V4Look.optical)
                words.padding(EdgeInsets(top: V4Look.item, leading: V4Look.tileInset, bottom: V4Look.tileInset, trailing: V4Look.tileInset))
            } else if show.kind == .episode && V4Corner.one {
                // N26: one text edge. The why sits in the title's column, the thumb rests 6 in on every side and the
                // well at the row's end, so the card is one row, not a row with a line hung under the picture
                HStack(alignment: .center, spacing: RDimension.space0) {
                    if let scene = show.scene {
                        V4Picture(scene: scene).frame(width: V4Look.figureThumb, height: V4Look.figureThumb)
                            .clipShape(RShape.rect(V4Corner.inner(V4Look.printRadius, inset: V4Look.inside + V4Look.optical)))
                    }
                    VStack(alignment: .leading, spacing: RDimension.space0) {
                        kindAndTitle
                        why.padding(.top, V4Look.inside)
                    }
                    .padding(.horizontal, V4Look.item)
                    .padding(.vertical, V4Look.inside + V4Look.optical)
                    Spacer(minLength: 0)
                    well(onPicture: false)
                }
                .padding(EdgeInsets(top: V4Look.inside + V4Look.optical, leading: V4Look.inside + V4Look.optical, bottom: V4Look.inside + V4Look.optical, trailing: V4Look.tileInset))
            } else if show.kind == .episode {
                HStack(spacing: RDimension.space0) {
                    if let scene = show.scene {
                        V4Picture(scene: scene).frame(width: V4Look.figureThumb, height: V4Look.figureThumb)
                            .clipShape(RShape.rect(V4Corner.inner(V4Look.printRadius, inset: V4Look.inside + V4Look.optical)))
                    }
                    VStack(alignment: .leading, spacing: RDimension.space0) { kindAndTitle }
                        .padding(.horizontal, V4Look.item)
                    Spacer(minLength: 0)
                    well(onPicture: false)
                }
                .padding(EdgeInsets(top: V4Look.inside + V4Look.optical, leading: V4Look.inside + V4Look.optical, bottom: RDimension.space0, trailing: V4Look.tileInset))
                why.padding(EdgeInsets(top: V4Look.inside, leading: V4Look.tileInset, bottom: V4Look.tileInset, trailing: V4Look.tileInset))
            } else {
                words.padding(V4Look.tileInset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .v4Paper(V4Corner.card(V4Look.figureRadius), look: look, dark: dark)
        .shadow(color: V4Look.contact, radius: 0.75, y: 1)
        .shadow(color: V4Look.cast, radius: 7, y: 6)
        .background(alignment: .top) {
            if picture, let scene = show.scene { V4Wash(scene: scene).offset(y: 180) }
        }
        // today the print is drawn as if in light; D1's ways follow the phone (03: nothing is forced light)
        .environment(\.colorScheme, look.forcedLight ? .light : scheme)
    }

    /// D1 C: the print is the picture and its paper edge (the essay figure's own `V4Print`); the kind, title and why
    /// sit on the page under it, a pair below, like a figure's caption. The episode is a small print beside its
    /// title, the play well at the row's end, the why under the row.
    private var pagePrint: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            if show.kind == .episode, let scene = show.scene {
                HStack(spacing: RDimension.space0) {
                    V4Print(episode: true, asked: look) { V4Picture(scene: scene) }
                        .frame(width: V4Look.figureThumb, height: V4Look.figureThumb)
                    VStack(alignment: .leading, spacing: RDimension.space0) { kindAndTitle }
                        .padding(.horizontal, V4Look.item)
                    Spacer(minLength: 0)
                    well(onPicture: false)
                }
                why.padding(.top, V4Look.pair)
            } else if let scene = show.scene {
                // the picture keeps its 200 inside the 6 edge, as on today's paper
                let height = V4Look.figurePanel + (look.framed ? 2 * V4Look.printEdge : 0)
                V4Print(asked: look) {
                    V4Picture(scene: scene)
                        .overlay { if show.kind == .clip { well(onPicture: true) } }
                }
                .frame(height: height)
                .background(alignment: .top) {
                    V4Wash(scene: scene).offset(y: height - V4Look.washTuck)
                }
                // the words start on the picture's edge inside the paper edge, not on the paper's own edge
                words.padding(EdgeInsets(top: V4Look.pair, leading: look.framed ? V4Look.optical : RDimension.space0, bottom: RDimension.space0, trailing: look.framed ? V4Look.optical : RDimension.space0))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // one element for VoiceOver, as the paper print reads: kind, title, why
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var kindAndTitle: some View {
        Text(show.label)
            .font(V4Look.geist(12, .medium))
            .tracking(0.2)
            .foregroundStyle(ink.label)
        if let title = show.title {
            Text(title)
                .font(V4Look.ink(16))
                .tracking(-0.1)
                .foregroundStyle(ink.title)
                .padding(.top, V4Look.inside)
        }
    }

    private var why: some View {
        Text(show.why)
            .font(V4Look.geist(14))
            .lineSpacing(3)
            .foregroundStyle(ink.why)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            kindAndTitle
            why.padding(.top, V4Look.pair)
        }
    }

    /// The play well. White on paper and over a picture; in dark, D1 A and C set the episode's well in the control
    /// surface with a top light and the hairline, so it is not a lit disc on a dark page.
    @ViewBuilder private func well(onPicture: Bool) -> some View {
        let sunk = look.darkWell(dark: dark, onPicture: onPicture)
        let glyph = Image(systemName: "play.fill")
            .font(V4Look.symbol(15))
            .frame(width: V4Look.playWell, height: V4Look.playWell)
        if sunk {
            glyph
                .foregroundStyle(V4Look.text)
                .background(RColor.surfaceControl, in: .circle)
                .rBoxShadows(RElevation.boxShadowStrokeInnerTop + RElevation.boxShadowStrokeOuter, radius: V4Look.playWell / 2)
                .shadow(color: V4Look.scrim.opacity(0.2), radius: 7, y: 6)
        } else {
            glyph
                .foregroundStyle(V4Look.printInk)
                .background(V4Look.paper.opacity(0.94), in: .circle)
                .shadow(color: V4Look.scrim.opacity(0.14), radius: 1, y: 1)
                .shadow(color: V4Look.scrim.opacity(0.2), radius: 7, y: 6)
        }
    }
}
#endif
