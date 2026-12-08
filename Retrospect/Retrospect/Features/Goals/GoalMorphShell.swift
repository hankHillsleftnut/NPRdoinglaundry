//
//  GoalMorphShell.swift
//  Goals B, "slide then rise": the lifted card. It sits over the goals tab from the tap until the card is home,
//  and is one drawing the whole way: the card's own paper growing from its slot to the whole page (0.40 · 1.0, the
//  corner from the card's to the screen's), the name and count line that never resize, the days on their way from
//  the grid to the bar row, and the page's words arriving where no day is. The page is the goal's name and count
//  line, Retro's line, the bars with their weeks' dates, then what GL-2 says (said, did this week, the pattern
//  guess, "turn off").
//  The way back: the bar's back button, VoiceOver's escape, or a pull on the bar. The card flies home on 0.55 · 0.84
//  from the finger's speed, its shape on 0.38 · 1.0, and the days follow m (NOTES §5 beat 6).
//  Reduce Motion: the page cross-fades in and out over 140 ms where it is, bars whole; nothing travels.
//
import SwiftUI

struct GoalMorphShell: View {
    let model: GoalMorphModel
    let data: any GoalsData
    /// "turn off" landed: the goal has left the list.
    let turnedOff: () -> Void

    var body: some View {
        ZStack {
            if let opened = model.opened {
                // the safe area is read here, then the page is laid out on the whole screen
                GeometryReader { safe in
                    let insets = safe.safeAreaInsets
                    GeometryReader { full in
                        TimelineView(.animation(paused: !model.isMoving)) { timeline in
                            GoalMorphScene(
                                model: model,
                                opened: opened,
                                data: data,
                                turnedOff: turnedOff,
                                date: timeline.date,
                                size: full.size,
                                origin: full.frame(in: .global).origin,
                                insets: insets
                            )
                        }
                    }
                    .ignoresSafeArea()
                }
            }
        }
        // the soft tap as the page lands, and as the card lands home (NOTES §5 beats 1 and 6)
        .sensoryFeedback(RHaptic.sheetSnap, trigger: model.landings)
    }
}

/// One frame of the lifted card.
private struct GoalMorphScene: View {
    let model: GoalMorphModel
    let opened: GoalMorphModel.Opened
    let data: any GoalsData
    let turnedOff: () -> Void
    let date: Date
    let size: CGSize
    let origin: CGPoint
    let insets: EdgeInsets

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The bar's height as laid out; a touch target until then.
    @State private var barHeight = RDimension.sizeTouchTarget

    /// The bar and the status bar over it: the scrolling page starts under this.
    private var barBlock: CGFloat {
        insets.top + barHeight
    }

    private var layout: GoalMorphLayout {
        GoalMorphLayout(
            cardWidth: opened.slot.width,
            page: size,
            pageTop: barBlock + REdgeAnchor.firstRowRest,
            headHeight: opened.headHeight,
            trendHeight: opened.trendHeight,
            scroll: model.scroll
        )
    }

    private var mid: CGPoint {
        CGPoint(x: size.width / 2, y: size.height / 2)
    }

    private var pose: GoalMorphPose {
        let home = CGPoint(x: opened.slot.midX - origin.x, y: opened.slot.midY - origin.y)
        return model.pose(at: date, home: home, mid: mid)
    }

    var body: some View {
        let pose = self.pose
        let layout = self.layout
        let shell = layout.size(k: pose.k)
        let radius = GoalMorphMath.lerp(
            RDisplayCorner.radius(forScreenSize: size),
            RDimension.radiusCard,
            GoalMorphMath.clamp(pose.k * GoalMorphSpec.cornerBy)
        )
        ZStack {
            // nothing under the lifted card takes a touch: a second card tapped meanwhile is ignored (09 B6)
            Color.clear.contentShape(Rectangle())
            page(pose, layout)
                .frame(width: shell.width, height: shell.height, alignment: .topLeading)
                .clipShape(RShape.rect(radius))
                .background { paper(pose, radius: radius) }
                .rotationEffect(.degrees(pose.rotation))
                .scaleEffect(pose.scale)
                .position(pose.centre)
        }
        .opacity(pose.opacity)
        .accessibilityAction(.escape) { close(pose) }
    }

    private func close(_ pose: GoalMorphPose) {
        model.close(from: pose, mid: mid, reduceMotion: reduceMotion)
    }

    /// The canvas as the page, the card's raised paper as the card, and the paper's shadow while it is off its place.
    private func paper(_ pose: GoalMorphPose, radius: CGFloat) -> some View {
        let raised = max(GoalMorphMath.clamp(pose.k * GoalMorphSpec.paperBy), pose.away)
        return ZStack {
            RShape.rect(radius).fill(RColor.backgroundCanvas)
            Color.clear.rRaised(radius).opacity(raised)
        }
    }

    private func page(_ pose: GoalMorphPose, _ layout: GoalMorphLayout) -> some View {
        let sections = 1 - GoalMorphMath.clamp(pose.k / GoalMorphSpec.sectionsBy)
        return VStack(spacing: RDimension.space0) {
            RTopBar(variant: .entry(.back(back: { close(pose) })))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
                .padding(.top, insets.top)
                .frame(width: size.width)
                .contentShape(Rectangle())
                .gesture(pull)
                .opacity(sections)
                // rows pass under the bar to the status bar
                .zIndex(1)
            ScrollView {
                content(pose, layout, sections: sections)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(!model.isAtRest)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                model.liveScroll = max(offset, 0)
            }
            .rPageEdges(active: model.isAtRest)
        }
        .frame(width: size.width, alignment: .topLeading)
    }

    /// A pull on the bar: the page follows the finger and folds toward the card; let go past 140 pt plus 0.166 s of
    /// speed and it flies home, short and it springs back.
    private var pull: some Gesture {
        DragGesture(minimumDistance: GoalMorphSpec.pullSlop, coordinateSpace: .global)
            .onChanged { model.pull($0.translation) }
            .onEnded { model.release($0.translation, velocity: $0.velocity) }
    }

    /// Everything under the bar, laid from the lifted card's top left (the bar's block is taken off, since the
    /// scroll starts under it).
    private func content(_ pose: GoalMorphPose, _ layout: GoalMorphLayout, sections: Double) -> some View {
        let origin = layout.origin(k: pose.k)
        let top = origin.y - barBlock
        let words = 1 - GoalMorphMath.clamp(pose.k / GoalMorphSpec.wordsBy)
        // Retro's line only shows where no day is: it waits for the top week to clear it, and goes before they return
        let daysTop = layout.daysTop(opened.weeks, k: pose.k, openElapsed: pose.openElapsed, m: pose.m)
        let clear = daysTop - (origin.y + layout.trendTop + layout.trendHeight) - GoalMorphSpec.wordsClear
        let trend = words * GoalMorphMath.clamp(Double(clear / GoalMorphSpec.wordsRamp))
        let dates = words * GoalMorphMath.clamp((pose.openElapsed - GoalMorphSpec.datesLead) / GoalMorphSpec.datesIn)
        return ZStack(alignment: .topLeading) {
            GoalMorphFace(
                title: opened.goal.title,
                weeks: opened.weeks,
                layout: layout,
                k: pose.k,
                m: pose.m,
                openElapsed: pose.openElapsed
            )
            .offset(y: -barBlock)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(opened.goal.line)
                .rText(.retroReading)
                .foregroundStyle(RColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: layout.pageColumn, alignment: .leading)
                .offset(x: origin.x, y: top + layout.trendTop + GoalMorphSpec.wordsRise * CGFloat(1 - words))
                .opacity(trend)
            weekDates(pose, layout, shown: dates)
            // the bars are read once, as the weeks' counts
            Color.clear
                .frame(width: layout.pageColumn, height: GoalMorphSpec.barArea)
                .offset(x: origin.x, y: top + layout.graphTop)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(opened.weeks.spokenCounts)
            GoalMorphSections(goalID: opened.goal.id, data: data) {
                model.finish()
                turnedOff()
            }
            .frame(width: layout.pageColumn, alignment: .leading)
            .padding(.leading, origin.x)
            .padding( // literal-ok: 1 - progress, not a size
                .top,
                max(top + layout.sectionsTop + GoalMorphSpec.sectionsRise * CGFloat(1 - sections), RDimension.space0)
            )
            .padding(.bottom, insets.bottom + RDimension.space16)
            .opacity(sections)
        }
        .frame(width: layout.size(k: pose.k).width, alignment: .topLeading)
    }

    /// Each week's first date under its first bar, as round 3.
    private func weekDates(_ pose: GoalMorphPose, _ layout: GoalMorphLayout, shown: Double) -> some View {
        ForEach(0 ..< GoalWeeks.weekCount, id: \.self) { week in
            let index = week * GoalWeeksGrid.letters.count
            let place = layout.date(index, k: pose.k)
            Text(Self.dateWords(index, today: opened.weeks.today))
                .rText(.metaLine) // a date is a label: Geist, as the page's other dates (mono only for figures, 20 Oct)
                .foregroundStyle(RColor.textLabel)
                .lineLimit(1)
                .fixedSize()
                .offset(x: place.x, y: place.y - barBlock)
                .opacity(shown)
                .accessibilityHidden(true)
        }
    }

    /// "9 nov": the day in slot `index`, counted back from today's slot.
    static func dateWords(_ index: Int, today: Int, now: Date = .now, calendar: Calendar = .current) -> String {
        let day = calendar.date(byAdding: .day, value: index - today, to: now) ?? now
        return day.formatted(.dateTime.day().month(.abbreviated)).lowercased()
    }
}

/// What GL-2 says, under the bars: the said line, "did this week" and its rows, the pattern guess, "turn off".
/// Keeps its model for as long as the card is lifted.
private struct GoalMorphSections: View {
    @State private var model: GoalModel
    /// The goal is gone (turned off).
    let gone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(goalID: String, data: any GoalsData, gone: @escaping () -> Void) {
        _model = State(initialValue: GoalModel(goalID: goalID, data: data))
        self.gone = gone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space8) {
            if let detail = model.detail {
                Text(detail.saidLine)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
                // your own words open their entry on the pushed page; here there is nowhere drawn to open one
                GoalPageSections(model: model, detail: detail)
                RPill(title: "turn off", style: .neutral) {
                    Task { await model.turnOff() }
                }
                .accessibilityHint("takes the goal off your list")
                .frame(maxWidth: .infinity)
            }
        }
        .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.settle, value: model.detail)
        .task { await model.load() }
        .onChange(of: model.state) { _, state in
            if state == .gone {
                gone()
            }
        }
    }
}
