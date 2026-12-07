//
//  V4SessionPage.swift
//  Retro Demo (DEBUG only): one session's page, v4 (F655): an article about his life, read to him like a podcast.
//  The picture on the first-row line, the title, "Here's what's going on.", chapters with their marker prints and
//  framed figures with the wash under them; the sentence being read is washed and the page follows the voice.
//  Under the article, the thread: his words on the right, Retro's paragraphs, a print between two of them.
//  The bar rests at the foot: the session pill, pause, stop. An earlier session offers "carry on from here".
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
                        V4Article(session: session, readIndex: run.readIndex, frames: frames)
                            .padding(.top, V4Look.group)
                    } else {
                        freshHeader
                    }
                    thread
                        .padding(.top, V4Look.section)
                    Color.clear.frame(height: V4Look.threadEnd).id("end")
                }
                .padding(.horizontal, V4Look.gutter)
                .padding(.top, V4Look.pageTop)
                // S1 A: the empty paper takes a touch too (a touch anywhere keeps a quiet session going)
                .frame(maxWidth: .infinity, minHeight: pageHeight, alignment: .topLeading)
                .contentShape(Rectangle())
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
                if run.quietEndsAt != nil { run.keepGoing() }
            })
            // tapping out of the field lowers the keyboard from that frame
            .simultaneousGesture(TapGesture().onEnded {
                if run.typing || jotting { Self.lowerKeyboard() }
                // S1 A: a touch keeps a quiet session going
                if run.quietEndsAt != nil { run.keepGoing() }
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
                guard now else { return }
                // P1: no curve of its own; the scroll rides the keyboard's own transaction
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: run.turns.count) { _, _ in
                guard Date().timeIntervalSince(lastDrag) > 4 else { return }
                withAnimation(reduceMotion ? nil : RMotion.standard(V4Look.threadFollow)) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: run.turns.filter(\.showShown).count) { _, _ in
                guard Date().timeIntervalSince(lastDrag) > 4 else { return }
                withAnimation(reduceMotion ? nil : RMotion.standard(V4Look.threadFollow)) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: run.turns.last?.paragraphs) { _, _ in
                guard !run.reading, Date().timeIntervalSince(lastDrag) > 4 else { return }
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
        .background(V4Look.canvas.ignoresSafeArea())
        // C3 A: the page's buttons fade as it lifts (140 ms) and come back if it's put down
        .overlay(alignment: .top) { top.opacity(lifted ? 0 : 1).animation(RMotion.standard(RNumber.motionDurationFast), value: lifted) }
        .overlay {
            // the paper rises under the bar, so the words fade before they reach it
            VStack(spacing: RDimension.space0) {
                Spacer(minLength: 0)
                LinearGradient(stops: [.init(color: V4Look.canvas.opacity(0), location: 0), .init(color: V4Look.canvas.opacity(0.92), location: 0.55), .init(color: V4Look.canvas, location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: run.isRunning ? V4Look.footFadeLive : V4Look.footFadeRest)
            }
            // T1 A: the paper rides the keyboard with the bar, so words never show under the field
            .ignoresSafeArea(.container)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) { foot.opacity(lifted ? 0 : 1).animation(RMotion.standard(RNumber.motionDurationFast), value: lifted) }
        .sheet(item: $keyAsked) { way in
            V4KeySheet { usePreview in
                keyAsked = nil
                run.start(way, preview: usePreview)
            }
            .presentationDetents([.height(380)])
        }
        .onAppear {
            if let startWith, !run.isRunning { begin(startWith) }
        }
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
        .accessibilityAction(named: "keep going") { if run.quietEndsAt != nil { run.keepGoing() } }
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
                            if let clip = lead.clip { V4ClipBadge(length: clip).padding(V4Look.item) }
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

    private var freshHeader: some View {
        VStack(alignment: .leading, spacing: V4Look.pair) {
            Text("new journal")
                .font(V4Look.ink(30))
                .foregroundStyle(V4Look.text)
            Text("today · \(Date().formatted(.dateTime.hour().minute()).lowercased())")
                .font(V4Look.geist(12))
                .foregroundStyle(V4Look.label)
        }
    }

    // MARK: The thread under the article

    @ViewBuilder private var thread: some View {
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
            }
            ForEach(Array(run.turns.enumerated()), id: \.element.id) { index, turn in
                let previousIsHim = index > 0 ? !run.turns[index - 1].isRetro : (past.last.map { !$0.0 } ?? false)
                let first = index == 0 && past.isEmpty
                Group {
                    if turn.isRetro {
                        V4RetroReply(paragraphs: turn.paragraphs, show: turn.show, showShown: turn.showShown, wet: turn.written)
                    } else {
                        V4HisWords(text: turn.paragraphs.first ?? "")
                    }
                }
                .padding(.top, first ? RDimension.space0 : (turn.isRetro && previousIsHim ? V4Look.item : V4Look.group))
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(reduceMotion ? nil : RMotion.standard(V4Look.lineArrive), value: run.turns.count)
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
                V4SessionBar(run: run, title: session?.title ?? "new journal") {
                    run.stop()
                    close()
                }
            } else {
                if session != nil, !jotting {
                    // the carry-on row steps aside while he types (140 ms)
                    carryOn
                        .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
                }
                V4ComposeBar(placeholder: session == nil ? "new journal" : "add to this journal…", lit: "mic", jotting: $jotting,
                             writes: session == nil ? nil : { run.send($0) }) {
                    begin(session == nil ? .fresh : .talk)
                }
            }
        }
        .padding(.horizontal, V4Look.gutter)
        .padding(.bottom, V4Look.pair)
        .animation(reduceMotion ? nil : RMotion.sheet, value: run.isRunning)
        .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationFast), value: jotting)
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
}

struct V4Article: View {
    let session: V4Session
    let readIndex: Int?
    var frames: V4Frames?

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
                .padding(.trailing, V4Look.markerRoom)
                .padding(.top, V4Look.pair)
            ForEach(Array(chapter.blocks.enumerated()), id: \.offset) { offset, block in
                let afterFigure = offset > 0 && { if case .figure = chapter.blocks[offset - 1] { return true } else { return false } }()
                switch block {
                case let .paragraph(text):
                    let start = starts[offset] ?? 0
                    V4Sentences(sentences: V4.sentences(text), start: start, current: readIndex)
                        .id("p\(start)")
                        .v4Track("p\(start)", in: frames)
                        .padding(.top, offset == .zero ? V4Look.pair : (afterFigure ? V4Look.group : V4Look.item))
                case let .figure(media, caption):
                    V4Figure(media: media, caption: caption)
                        .padding(.top, V4Look.item)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            V4Print(small: true) { V4Picture(scene: chapter.marker) }
                .frame(width: V4Look.marker, height: V4Look.marker)
                .rotationEffect(.degrees(index % 2 == 1 ? 2 : -2))
                .padding(.top, V4Look.optical)
        }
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
struct V4ShowPrint: View {
    let show: V4Show

    var body: some View {
        let picture = show.kind == .image || show.kind == .clip
        VStack(alignment: .leading, spacing: RDimension.space0) {
            if picture, let scene = show.scene {
                V4Picture(scene: scene)
                    .frame(height: V4Look.figurePanel)
                    .clipShape(RShape.rect(V4Look.printRadius))
                    .overlay { if show.kind == .clip { whiteWell } }
                    .padding([.top, .horizontal], V4Look.inside + V4Look.optical)
                words.padding(EdgeInsets(top: V4Look.item, leading: V4Look.tileInset, bottom: V4Look.tileInset, trailing: V4Look.tileInset))
            } else if show.kind == .episode {
                HStack(spacing: RDimension.space0) {
                    if let scene = show.scene {
                        V4Picture(scene: scene).frame(width: V4Look.figureThumb, height: V4Look.figureThumb).clipShape(RShape.rect(V4Look.printRadius))
                    }
                    VStack(alignment: .leading, spacing: RDimension.space0) { kindAndTitle }
                        .padding(.horizontal, V4Look.item)
                    Spacer(minLength: 0)
                    whiteWell
                }
                .padding(EdgeInsets(top: V4Look.inside + V4Look.optical, leading: V4Look.inside + V4Look.optical, bottom: RDimension.space0, trailing: V4Look.tileInset))
                why.padding(EdgeInsets(top: V4Look.inside, leading: V4Look.tileInset, bottom: V4Look.tileInset, trailing: V4Look.tileInset))
            } else {
                words.padding(V4Look.tileInset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(V4Look.paper, in: RShape.rect(V4Look.figureRadius))
        .overlay(RShape.rect(V4Look.figureRadius).stroke(V4Look.strokeOuter, lineWidth: RDimension.sizeBorderHairline))
        .shadow(color: V4Look.contact, radius: 0.75, y: 1)
        .shadow(color: V4Look.cast, radius: 7, y: 6)
        .background(alignment: .top) {
            if picture, let scene = show.scene { V4Wash(scene: scene).offset(y: 180) }
        }
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder private var kindAndTitle: some View {
        Text(show.label)
            .font(V4Look.geist(12, .medium))
            .tracking(0.2)
            .foregroundStyle(V4Look.printLabel)
        if let title = show.title {
            Text(title)
                .font(V4Look.ink(16))
                .tracking(-0.1)
                .foregroundStyle(V4Look.printInk)
                .padding(.top, V4Look.inside)
        }
    }

    private var why: some View {
        Text(show.why)
            .font(V4Look.geist(14))
            .lineSpacing(3)
            .foregroundStyle(V4Look.printInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            kindAndTitle
            why.padding(.top, V4Look.pair)
        }
    }

    private var whiteWell: some View {
        Image(systemName: "play.fill")
            .font(V4Look.symbol(15))
            .foregroundStyle(V4Look.printInk)
            .frame(width: V4Look.playWell, height: V4Look.playWell)
            .background(V4Look.paper.opacity(0.94), in: .circle)
            .shadow(color: V4Look.scrim.opacity(0.14), radius: 1, y: 1)
            .shadow(color: V4Look.scrim.opacity(0.2), radius: 7, y: 6)
    }
}
#endif
