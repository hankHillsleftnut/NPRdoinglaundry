//
//  YouPage.swift
//  V2.you · the You tab (Paper YO-1 1G5Y-0 at rest, YO-2 1G8E-0 searched; slots 16IK-0, 16IQ-0). One page:
//  the title bar ("you" + your picture, 1G7X-0), then 20 down on the 24 margins, the search field, and
//  either the map (1G6Z-0) and the two rows (1G6L-0), 24 apart, or, once you ask, what was found, its
//  sources and "only what's certain" (1G9Y-0, 1G97-0, 1G91-0), 32 apart. While the answer is being written
//  (change 17) the same column shows one line saying what is happening, the place the answer will land,
//  and the sources found so far (`results`). The change is in place: the map
//  gives way with the blur replace (Reduce Motion: a cross-fade). "list" (1G81-0) and your picture are
//  drawn as Paper in the launcher. The live tab hides the list, and its picture is information
//  (YO.mount); settings lives at the drawer foot. The page ends at the tab bar's progressive blur.
//  A named orb opens its sheet (YO-4) through the RSheetHost the tab sits in.
//
import SwiftUI

struct YouPage: View {
    /// What the title bar carries on its right, in Paper's order (1G7Y-0): "list", then your picture.
    enum Trailing: CaseIterable {
        case list, picture

        @MainActor var view: AnyView {
            switch self {
            case .list: AnyView(ListPill())
            case .picture: AnyView(YouPicture())
            }
        }
    }

    static let trailing: [Trailing] = [.list, .picture]

    @Bindable var model: YouModel
    let navigator: YouNavigator
    /// The live root owns the visibility-gated load; standalone pages load themselves.
    var loadsOnAppear = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// F548: how far the title has gone small as the content scrolls under the bar (RTitleCollapse)
    @State private var titleCollapse = RTitleProgress()
    @Environment(\.shellTab) private var shellTab
    /// O2 B: the shell's pill at the foot is the ask (nil outside the shell and under any other look).
    @Environment(\.shellFootInput) private var foot
    @State private var footQuestion = ""

    /// F614: the page as it arrives after the lock: up, at rest (the map and its rows), with no sheet over it.
    static func stagesLockArrival(shown: Bool, phase: YouModel.Phase, showsResults: Bool, sheetOpen: Bool) -> Bool {
        shown && phase == .rest && !showsResults && !sheetOpen
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(
                title: "you",
                trailing: .content(!model.nodeRefs.isEmpty ? Self.trailing.map(\.view) : [AnyView(YouPicture(opensSettings: false))]),
                collapse: titleCollapse
            ))
            // F614: after the lock the title develops in place, last
            .rLockArrival(.title)
            // rows pass under the title on their way to the status bar's edge
            .zIndex(1)
            ScrollView {
                VStack(alignment: .leading, spacing: model.showsResults ? RDimension.space8 : RDimension.space6) {
                    if model.showsAsk, foot == nil {
                        Group {
                            if RInputLook.current.usesOneField {
                                // O2 A: the one field, in the ask's own place under the title. No clear ×: deleting
                                // the words goes back to the map, as it does today
                                RRetroField(placeholder: Self.askWords, text: $model.query, verb: .search) { _ in
                                    Task { await model.ask() }
                                }
                            } else {
                                RSearchField(
                                    placeholder: Self.askWords,
                                    text: $model.query,
                                    onSubmit: { Task { await model.ask() } },
                                    // no listening for search is drawn: the mic opens the field and its dictation (YO-D6)
                                    micFocusesField: true
                                )
                            }
                        }
                        // F614: after the lock the field develops in place, as the journal's box does
                        .rLockArrival(.box)
                    }
                    Group {
                        if case let .failed(failure, _) = model.phase {
                            REmptyLine(
                                line: failure.searchLine,
                                action: failure.canRetrySearch ? .init(title: "try again") { Task { await model.retry() } } : nil
                            )
                        } else if model.showsResults {
                            results
                        } else {
                            rest
                        }
                    }
                    .transition(.rBlurReplace(reduceMotion: reduceMotion))
                }
                .padding(.top, REdgeAnchor.firstRowRest) // F556: the one resting line on every tab page
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.bottom, RDimension.space8)
                // one clock for everything a search moves: the line, the card landing, the rows taking their
                // numbers and their places. `gentle`: a large layout change, calm, no overshoot.
                .rAnimation(RMotion.gentle, value: model.step)
                .rAnimation(RMotion.snappy, value: model.onlyCertain)
            }
            .scrollDismissesKeyboard(.interactively)
            // O2 B: the last row rests clear of the pill at the foot
            .shellFootRoom()
            // F256: a page that fits the screen doesn't move under a pull (it rubber-banded down 120 pt
            // and sprang back on the phone, read as the page jumping); it scrolls once it is taller
            .scrollBounceBehavior(.basedOnSize)
            // F659: the map and its rows whoosh in on load, on a swipe in and on coming back to the app, as the
            // podcasts' cards do (only once the rest is read, so a search and its clearing never replay it)
            .rArrivalReplay(shown: shellTab.isShown, ready: model.restState.value != nil)
            .rCollapsesTitle(titleCollapse)
            // rows run on under the title and the tabs, where the page's edges soften them
            // F241 page edges: the bottom runs behind the tab bar to the screen's foot, in the shell and out of
            // it (YO-2 under the launcher's bar showed rows sharp under the tab labels, walkthrough 16 Nov)
            .rPageEdges()
        }
        .shellPageCanvas() // F556: the shell's canvas, so a neighbour's shadow is never cut at the seam
        // F614: under the Face ID lock this page arrives part by part (the map, then its rows) when it is the page
        // up and at rest; in any other state (and with a page pushed over it, `YouStack`) the root dissolves it whole
        .preference(key: LockArrivalStagedKey.self, value: Self.stagesLockArrival(
            shown: shellTab.isShown, phase: model.phase, showsResults: model.showsResults, sheetOpen: model.sheetOpen
        ))
        // YO-4: a node's sheet over the page, at the full detent (a sibling, so it never nests another request)
        .background {
            Color.clear.rSheet(isPresented: $model.sheetOpen, detent: .full) {
                VStack(alignment: .leading, spacing: RDimension.space4) {
                    if let node = model.node {
                        NodeSheet(node: node, answer: { answer in Task { await model.answer(answer) } }, close: { model.sheetOpen = false })
                    } else {
                        RIconButton(symbol: "chevron.down", label: "close", role: .sheetHeader) { model.sheetOpen = false }
                    }
                    switch model.nodeState {
                    case .loading: REmptyLine(line: "loading…")
                    case .offline: REmptyLine(
                            line: "you're offline. try again when you're connected.",
                            action: .init(title: "try again") { Task { await model.retryNode() } }
                        )
                    case let .failed(failure): REmptyLine(
                            line: failure.isSaidNotRight
                                ? Flows.Failure.saidNotRightLine
                                : (failure.kind == .notFound ? "this isn't here any more" : "couldn't load this. try again."),
                            action: failure.isRetryable ? .init(title: "try again") { Task { await model.retryNode() } } : nil
                        )
                    case .content: EmptyView()
                    }
                }
            }
        }
        .onChange(of: navigator.pendingNode) {
            Task { await Self.openPending(navigator, in: model) }
        }
        .onChange(of: model.query) { _, query in
            // the field's × (or deleting every word) goes back to the map
            if query.isEmpty, model.phase != .rest {
                model.clear()
            }
        }
        .task {
            if loadsOnAppear {
                await model.load()
            }
        }
        // O2 B: the ask is the shell's pill at the foot; a tap on the tab again goes back to the map
        .onAppear(perform: registerFootAsk)
        .onChange(of: shellTab.reselects) { _, _ in
            if foot != nil, model.phase != .rest { model.query = "" }
        }
        .accessibilityIdentifier("screen.you")
    }

    /// You's words in the field, the same in every look.
    static let askWords = "ask anything about yourself"

    /// O2 B: what the pill at the foot is on You. The question is asked from the foot and the pill empties; the
    /// answer lands at the top of the page, where the field used to be. The asked question is kept as the model's
    /// query, so emptying it (a tap on the you tab again, with or without VoiceOver) brings the map back.
    private func registerFootAsk() {
        guard let foot, model.showsAsk else { return }
        let model = model
        let draft = $footQuestion
        foot.set(ShellFootInput.Entry(
            placeholder: Self.askWords,
            label: Self.askWords,
            text: draft,
            verb: .search,
            submit: { words in
                model.query = words
                draft.wrappedValue = ""
                Task { await model.ask() }
            }
        ), for: .you)
    }

    // MARK: YO-1 at rest

    enum RestRow: Equatable {
        case whatIKnow
        /// nil: not known yet (the row is drawn, its line pending).
        case sources(String?)
        case question(String)
    }

    /// The width the pending sources line takes (redacted, never read).
    static let sourcesPlaceholder = "4 connected · 4 need you"

    /// Reserve the longest canonical source lines at the row's actual width and text size. The
    /// hidden copies share its font and never enter the accessibility tree.
    static func sourcesRow(_ subline: String?) -> some View {
        YouNavRow(
            title: "your sources",
            subline: subline ?? sourcesPlaceholder,
            information: true,
            prominent: true,
            pending: subline == nil,
            reservedSublines: [sourcesPlaceholder, "0 connected · 1 needs you", sourcesLine([]), sourcesOffline, sourcesFailed]
        )
    }

    /// The sources row, counted the way the sources page counts it: connected (or syncing) are "connected",
    /// the ones that stopped working are "need you", and a source that was never connected is not counted.
    static func sourcesLine(_ sources: [Flows.SourceSummary]) -> String {
        let connected = sources.filter { $0.status == .connected || $0.status == .syncing }.count
        let needs = sources.filter { $0.status == .needsYou }.count
        if connected == 0, needs == 0 {
            return "retro reads only what you write here"
        }
        return needs == 0 ? "\(connected) connected" : "\(connected) connected · \(needs) \(needs == 1 ? "needs" : "need") you"
    }

    /// The rows at rest. Both standing rows are there before the data is (F256: the page never grows
    /// under the map); only the sample's waiting question is added once it is known.
    static func restRows(for rest: Flows.YouAtRest?) -> [RestRow] {
        var rows: [RestRow] = [
            .whatIKnow,
            .sources(rest.map { sourcesLine($0.sources) }),
        ]
        if let about = rest?.questionAbout {
            rows.append(.question(about))
        }
        return rows
    }

    /// The rows for the read's state. Only a read still on its way leaves the sources line pending;
    /// one that failed with nothing held says so in the row (#399: the quiet bar would look like
    /// loading for good, and VoiceOver would read the row with no line).
    static func restRows(in state: Flows.YouState<Flows.YouAtRest>) -> [RestRow] {
        switch state {
        case .loading: restRows(for: nil)
        case let .content(rest): restRows(for: rest)
        case let .offline(rest): rest.map { restRows(for: $0) } ?? [.whatIKnow, .sources(sourcesOffline)]
        case .failed: [.whatIKnow, .sources(sourcesFailed)]
        }
    }

    /// The sources line when the first read failed: the failure line's own words, short.
    static let sourcesOffline = "you're offline"
    static let sourcesFailed = "couldn't load this"

    /// A belief picked on a pushed page opens in this page's sheet, once.
    static func openPending(_ navigator: YouNavigator, in model: YouModel) async {
        guard let ref = navigator.pendingNode else { return }
        navigator.pendingNode = nil
        await model.openNode(ref: ref)
    }

    private var openOrb: ((String) -> Void)? {
        guard !model.nodeRefs.isEmpty else { return nil }
        return { name in
            guard let ref = model.nodeRefs[name] else { return }
            Task { await model.openNode(ref: ref) }
        }
    }

    /// The at-rest column, laid out at its final size from the first frame (F256): the map, then the
    /// rows, always. While the rows' data is on its way they keep their place and height (the sources
    /// line a quiet bar), so nothing arrives under the drawn map and nothing below it moves. A failure
    /// line goes under the rows, never between the map and them.
    private var rest: some View {
        VStack(alignment: .leading, spacing: RDimension.space6) {
            // F614: after the lock the map settles in from depth, out of the lock's own map, and the rows follow it
            Group {
                if !model.nodeRefs.isEmpty {
                    YouMap(open: openOrb)
                } else {
                    YouMap(open: openOrb, labels: false, areaLabels: model.mapLabels)
                }
            }
            .rLockArrival(.piece(0))
            REvidenceGroup {
                ForEach(Array(Self.restRows(in: model.restState).enumerated()), id: \.offset) { _, row in
                    switch row {
                    case .whatIKnow:
                        YouNavRow(
                            title: "what i know about you",
                            subline: "every fact and guess, each one you can fix",
                            action: { navigator.push(.whatIKnow) },
                            prominent: true
                        )
                    case let .sources(subline):
                        Self.sourcesRow(subline)
                    case let .question(about):
                        // The sample keeps Paper's waiting row; live data invents no question.
                        YouNavRow(title: "one question waiting", subline: "about \(about)", prominent: true)
                    }
                }
            }
            .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationSlow), value: model.restState)
            .rLockArrival(.piece(1))
            // F614: the offline or failed line arrives after the rows, never ahead of them behind the lock's map
            Group {
                switch model.restState {
                case .loading, .content: EmptyView()
                case .offline: REmptyLine(
                        line: "you're offline. try again when you're connected.",
                        action: .init(title: "try again") { Task { await model.load() } }
                    )
                case let .failed(failure):
                    REmptyLine(
                        line: "couldn't load this. try again.",
                        action: failure.isRetryable ? .init(title: "try again") { Task { await model.load() } } : nil
                    )
                }
            }
            .rLockArrival(.piece(2))
        }
    }

    // MARK: YO-2 searching and found

    /// One column for the whole of a search, so nothing is rebuilt between its moments: the line while
    /// a question is out, then the card's place (its outline, then the card), then the rows (found so
    /// far, then the answer's).
    private var results: some View {
        VStack(alignment: .leading, spacing: RDimension.space8) {
            VStack(alignment: .leading, spacing: RDimension.space5) {
                if let search = model.search {
                    SearchStatusLine(line: search.line)
                        .transition(.rBlurReplace(reduceMotion: reduceMotion))
                }
                ZStack(alignment: .top) {
                    if let answer = model.shownAnswer {
                        Group {
                            if answer.kind == .abstained, let reason = answer.abstainReason {
                                REmptyLine(line: reason.words)
                            } else {
                                AnswerCard(answer: answer, secondLine: model.secondLine)
                            }
                        }
                        .transition(.rBlurReplace(reduceMotion: reduceMotion))
                    } else {
                        AnswerSkeleton()
                            .transition(.rBlurReplace(reduceMotion: reduceMotion))
                    }
                }
            }
            if !model.rows.isEmpty {
                // found so far, then the answer's: the list settles as a whole when the answer lands (rows
                // changing places one by one cross over each other and print double for a few frames)
                SourceList(label: model.search == nil ? "sources" : "sources so far", sources: model.rows) { destination in
                    Task { await openSource(destination) }
                }
                .id(model.search == nil)
                .transition(.rBlurReplace(reduceMotion: reduceMotion))
            }
            if model.search == nil, model.offersOnlyCertain {
                OnlyCertainRow(isOn: $model.onlyCertain)
                    .padding(.top, RDimension.space2) // Paper 1G91-0: 8 more than the 32
            }
        }
    }

    func openSource(_ destination: Flows.SourceOpen) async {
        switch destination {
        case let .entry(id): navigator.push(.app(.entry(id: id)))
        case let .source(kind, id): navigator.push(.source(kind + ":" + id))
        case let .node(ref): await model.openNode(ref: ref)
        }
    }
}

/// "list" (1G81-0): a 36 wash capsule, 12 in, Geist 14 medium. Its view isn't drawn: inert (YO-D2).
private struct ListPill: View {
    var body: some View {
        Text("list")
            .rText(.textMdMedium)
            .foregroundStyle(RColor.textPrimary)
            .padding(.horizontal, RDimension.space3)
            .frame(height: RDimension.sizeControlIcon)
            .background(RColor.surfaceWash, in: RShape.pill)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .youInert()
    }
}

/// Your picture (1G7Z-0): a 36 sky disc with a warm light at its top right, a rim and a hairline. Paper
/// says it opens settings (ST-1, another group): it does when a stack above can push ST-1 (the app route
/// table, G0); otherwise it is drawn as Paper but inert (YO-D14).
struct YouPicture: View {
    var opensSettings = true
    @Environment(\.appRouter) private var router
    @Environment(\.settingsData) private var settingsData

    /// The picture opens settings only where the settings page has its data; without it the page would be blank (inert instead).
    static func opensSettingsPage(hasSettingsData: Bool, opener: (() -> Void)?) -> (() -> Void)? {
        hasSettingsData ? opener : nil
    }

    var body: some View {
        if !opensSettings {
            disc
                .accessibilityLabel("your picture")
        } else if let open = Self.opensSettingsPage(hasSettingsData: settingsData != nil, opener: router.opener(.settings(.hub))) {
            Button(action: open) {
                // the 36 disc, in a 44 target
                disc
                    .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
                    .contentShape(Rectangle())
            }
            .rButtonStyle(RPressStyle())
            // the target's extra 8 overhangs the bar's layout, so the disc sits where Paper draws it
            .padding(-(RDimension.sizeTouchTarget - RDimension.sizeControlIcon) / 2) // literal-ok: half on each side
            .accessibilityLabel("settings")
            .accessibilityIdentifier("you.picture")
        } else {
            disc
                .accessibilityElement()
                .accessibilityLabel("settings")
                .accessibilityAddTraits(.isButton)
                .youInert()
        }
    }

    private var disc: some View {
        Circle()
            .fill(RColor.mapNodeSelf)
            .overlay {
                // Paper: amber-200 from 80% / 15%, fading by 55%; the palette has no semantic token here,
                // so the map's theme node (amber) stands in (YO-D23)
                Circle().fill(
                    RadialGradient(
                        colors: [RColor.mapNodeTheme, RColor.mapNodeTheme.opacity(0)],
                        center: UnitPoint(x: 0.8, y: 0.15), // literal-ok: Paper 1GAE-0 gradient centre
                        startRadius: RDimension.space0,
                        endRadius: RDimension.sizeControlIcon * 0.55 * 1.4 // literal-ok: Paper fades by 55% of the diagonal
                    )
                )
            }
            .overlay(Circle().strokeBorder(RColor.depthStrokeInnerTop, lineWidth: RDimension.sizeBorderDefault))
            .overlay(Circle().stroke(RColor.depthStrokeOuter, lineWidth: RDimension.sizeBorderHairline))
            .frame(width: RDimension.sizeControlIcon, height: RDimension.sizeControlIcon)
    }
}
