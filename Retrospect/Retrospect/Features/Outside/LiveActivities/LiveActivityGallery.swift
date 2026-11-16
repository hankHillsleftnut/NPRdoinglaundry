//
//  LiveActivityGallery.swift
//  L-live (changes 53, 54; F280 compliance pass): the launcher's liveActivities, so every Live Activity
//  state can be filmed on demand (`-Screen liveActivities -State <state> -Appearance light|dark`). The
//  cards are the extension's own views (LiveActivities/SlipViews.swift) on stand-ins for the system's
//  surfaces, as the spec board draws them (state/research/live-activity-spec-board.png). The stand-ins'
//  corners and the camera's width are APPROXIMATE (Apple publishes neither); the widget never draws them.
//  `live` starts the real Live Activities (DEBUG trigger) and lists the capture attempts. Debug only.
//
#if DEBUG
import ActivityKit
import SwiftUI

enum LiveActivityGallery {
    static let states = [
        "capture-lock",
        "capture-island",
        "capture-standby",
        "capture-dimmed",
        "session-lock",
        "session-island",
        "session-standby",
        "small",
        "film-capture",
        "film-session",
        "live",
    ]

    /// Stand-in sizes for the system's surfaces on a 393-point phone (HIG Specifications). Radii and the
    /// camera are approximate.
    enum Stage {
        static let card: CGFloat = 371
        static let cardRadius: CGFloat = 24
        static let compactSide: CGFloat = 52.33
        static let compactHeight: CGFloat = 36.67
        static let camera: CGFloat = 126
        static let minimal: CGFloat = 36.67
        static let limited: CGFloat = 28
        static let expandedRadius: CGFloat = 44
        static let expandedMargin: CGFloat = 18
        static let standByWidth: CGFloat = 852
        static let standByHeight: CGFloat = 393
        static let standByRadius: CGFloat = 55
        static let fit: CGFloat = 0.44
        static let watch = CGSize(width: 184, height: 80.5)
        static let carPlay = CGSize(width: 240, height: 78)
        static let smallRadius: CGFloat = 20
    }

    static let started = Date().addingTimeInterval(-14)
    static let episodeID = "6f1c2a52-6f0e-4d8b-9a55-0c1d2e3f4a5b"
    static let session = SessionActivityAttributes(episodeID: episodeID, title: "The week you kept choosing the river", minutes: 12, window: "saturday session")
    static let hook = "The river came up three times this week."

    static func capture(_ phase: CaptureActivityAttributes.ContentState.Phase) -> CaptureActivityAttributes.ContentState {
        switch phase {
        case .recording: .init(phase: .recording, startedAt: started)
        case .processing: .init(phase: .processing, startedAt: started, length: 42)
        case .filed: .init(phase: .filed, startedAt: started, length: 42, label: "work")
        case .saved: .init(phase: .saved, startedAt: started, length: 42)
        case .kept: .init(phase: .kept, startedAt: started, length: 42)
        case .failed: .init(phase: .failed, startedAt: started)
        }
    }

    static func sessionState(_ phase: SessionActivityAttributes.ContentState.Phase) -> SessionActivityAttributes.ContentState {
        switch phase {
        case .ready: .init(phase: .ready, hook: hook)
        case .playing: .init(
                phase: .playing,
                hook: hook,
                part: 2,
                parts: 4,
                partStartedAt: Date().addingTimeInterval(-70),
                partEndsAt: Date().addingTimeInterval(130)
            )
        case .listened: .init(phase: .listened, hook: hook)
        }
    }

    static func page(_ state: String) -> AnyView {
        pages[state]?() ?? AnyView(LockPage(kind: .capture))
    }

    private static let pages: [String: () -> AnyView] = [
        "capture-island": { AnyView(IslandPage(kind: .capture)) },
        "capture-standby": { AnyView(StandByPage(kind: .capture)) },
        "capture-dimmed": { AnyView(DimmedPage()) },
        "session-lock": { AnyView(LockPage(kind: .session)) },
        "session-island": { AnyView(IslandPage(kind: .session)) },
        "session-standby": { AnyView(StandByPage(kind: .session)) },
        "small": { AnyView(SmallPage()) },
        "film-capture": { AnyView(FilmPage(kind: .capture)) },
        "film-session": { AnyView(FilmPage(kind: .session)) },
        "live": { AnyView(LivePage()) },
    ]

    enum Kind { case capture, session }
}

// MARK: - Surfaces (stand-ins)

/// The lock screen's card: the activity's tint, 371 wide (the corner is the system's; approximate here).
private struct LockCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(width: LiveActivityGallery.Stage.card)
            .background(RColor.surfaceSecondaryAction, in: RShape.rect(LiveActivityGallery.Stage.cardRadius))
    }
}

/// The camera, drawn so the island's content can be seen wrapping it.
private struct Camera: View {
    var body: some View {
        RShape.pill.fill(RColor.textPrimary.opacity(0.12))
            .frame(width: LiveActivityGallery.Stage.camera, height: LiveActivityGallery.Stage.compactHeight - RDimension.space1)
            .environment(\.colorScheme, .dark)
    }
}

/// Compact: leading and trailing, each 52.33, snug to the camera.
private struct CompactPill<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: RDimension.space0) {
            leading().frame(width: LiveActivityGallery.Stage.compactSide, alignment: .leading)
            Camera()
            trailing().frame(width: LiveActivityGallery.Stage.compactSide, alignment: .trailing)
        }
        .padding(.horizontal, RDimension.space2)
        .frame(height: LiveActivityGallery.Stage.compactHeight)
        .background(Color.black, in: RShape.pill)
        .environment(\.colorScheme, .dark)
    }
}

/// A round island: minimal (36.67) or the iOS 27 limited width (28).
private struct RoundIsland<Content: View>: View {
    let size: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(width: size, height: size)
            .background(Color.black, in: Circle())
            .environment(\.colorScheme, .dark)
    }
}

/// Expanded: .leading and .trailing beside the camera, .bottom under everything (no "forehead").
private struct ExpandedIsland<Leading: View, Trailing: View, Bottom: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let bottom: () -> Bottom

    var body: some View {
        VStack(spacing: RDimension.space2) {
            HStack(spacing: RDimension.space2) {
                leading().frame(maxWidth: .infinity, alignment: .leading)
                Camera()
                trailing().frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: LiveActivityGallery.Stage.compactHeight + RDimension.space2)
            bottom()
        }
        .padding(LiveActivityGallery.Stage.expandedMargin)
        .frame(width: LiveActivityGallery.Stage.card)
        .background(Color.black, in: RShape.rect(LiveActivityGallery.Stage.expandedRadius))
        .environment(\.colorScheme, .dark)
    }
}

private struct Caption: View {
    let text: String

    var body: some View {
        Text(text).font(.system(.caption, design: .monospaced)).foregroundStyle(RColor.textLabel)
    }
}

/// A lock-screen-like page: the wallpaper's soft wash, the time, the cards at the bottom.
private struct Wallpaper<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [RColor.accentDefault.opacity(0.18), RColor.backgroundCanvas, RColor.backgroundUnderlay],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            VStack(spacing: RDimension.space3) {
                Text("Saturday 14 November").font(.system(.headline)).foregroundStyle(RColor.textPrimary.opacity(0.7))
                Text("9:41").font(.system(size: 84, weight: .semibold, design: .rounded)) // literal-ok: stand-in for the system lock screen clock
                    .foregroundStyle(RColor.textPrimary.opacity(0.75))
                Spacer(minLength: RDimension.space4)
                content()
            }
            .padding(.top, RDimension.space8)
            .padding(.bottom, RDimension.space6)
        }
    }
}

// MARK: - Pages

private struct LockPage: View {
    let kind: LiveActivityGallery.Kind

    var body: some View {
        Wallpaper {
            VStack(spacing: RDimension.space2) {
                switch kind {
                case .capture:
                    ForEach(CaptureActivityAttributes.ContentState.Phase.allCases, id: \.self) { phase in
                        LockCard { CaptureSlip(state: LiveActivityGallery.capture(phase)) }
                    }
                    LockCard { CaptureSlip(state: LiveActivityGallery.capture(.processing), stale: true) }
                    Caption(text: "last: stale (past its stale date)")
                case .session:
                    ForEach(SessionActivityAttributes.ContentState.Phase.allCases, id: \.self) { phase in
                        LockCard { SessionSlip(attributes: LiveActivityGallery.session, state: LiveActivityGallery.sessionState(phase)) }
                    }
                    LockCard { SessionSlip(attributes: LiveActivityGallery.session, state: .init(phase: .ready, hook: nil)) }
                    LockCard { SessionSlip(attributes: LiveActivityGallery.session, state: LiveActivityGallery.sessionState(.ready), stale: true) }
                    Caption(text: "last two: the hook hidden; the window over (stale)")
                }
            }
        }
    }
}

private struct IslandPage: View {
    let kind: LiveActivityGallery.Kind

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space2) {
                switch kind {
                case .capture:
                    ForEach([CaptureActivityAttributes.ContentState.Phase.recording, .processing, .filed], id: \.self) { phase in
                        let state = LiveActivityGallery.capture(phase)
                        Caption(text: "\(phase.rawValue) · compact, minimal, limited (28)")
                        HStack(spacing: RDimension.space2) {
                            CompactPill { CaptureIslandLeading(state: state) } trailing: { CaptureIslandTrailing(state: state) }
                            RoundIsland(size: LiveActivityGallery.Stage.minimal) { CaptureIslandMinimal(state: state) }
                            RoundIsland(size: LiveActivityGallery.Stage.limited) { CaptureIslandLimited(state: state) }
                        }
                    }
                    ForEach([CaptureActivityAttributes.ContentState.Phase.recording, .filed], id: \.self) { phase in
                        let state = LiveActivityGallery.capture(phase)
                        Caption(text: "\(phase.rawValue) · expanded (leading, trailing, bottom)")
                        ExpandedIsland {
                            CaptureIslandExpandedLeading(state: state)
                        } trailing: {
                            CaptureIslandExpandedTrailing(state: state)
                        } bottom: {
                            CaptureIslandExpandedBottom(state: state)
                        }
                    }
                case .session:
                    ForEach(SessionActivityAttributes.ContentState.Phase.allCases, id: \.self) { phase in
                        let state = LiveActivityGallery.sessionState(phase)
                        Caption(text: "\(phase.rawValue) · compact, minimal, limited, expanded")
                        HStack(spacing: RDimension.space2) {
                            CompactPill { SessionIslandLeading(state: state) } trailing: {
                                SessionIslandTrailing(attributes: LiveActivityGallery.session, state: state)
                            }
                            RoundIsland(size: LiveActivityGallery.Stage.minimal) {
                                SessionIslandMinimal(attributes: LiveActivityGallery.session, state: state)
                            }
                            RoundIsland(size: LiveActivityGallery.Stage.limited) { SessionIslandLimited() }
                        }
                        ExpandedIsland {
                            SessionIslandExpandedLeading(attributes: LiveActivityGallery.session, state: state)
                        } trailing: {
                            SessionIslandExpandedTrailing(attributes: LiveActivityGallery.session, state: state)
                        } bottom: {
                            SessionIslandExpandedBottom(attributes: LiveActivityGallery.session, state: state)
                        }
                    }
                }
            }
            .padding(RDimension.space4)
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
    }
}

/// StandBy: the 1x lock view, scaled 2x as the system does, on the default (black) background.
private struct StandByPage: View {
    let kind: LiveActivityGallery.Kind

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            Caption(text: "standby: 852 × 393, the 1× view scaled 2× by the system (shown at 44%)")
            ForEach(0 ..< 2) { index in
                ZStack {
                    Color.black
                    Group {
                        switch kind {
                        case .capture:
                            CaptureSlip(state: LiveActivityGallery.capture(index == 0 ? .recording : .filed), surface: .standBy)
                        case .session:
                            SessionSlip(
                                attributes: LiveActivityGallery.session,
                                state: LiveActivityGallery.sessionState(index == 0 ? .ready : .playing),
                                surface: .standBy
                            )
                        }
                    }
                    .frame(width: LiveActivityGallery.Stage.card)
                    .scaleEffect(2)
                }
                .frame(width: LiveActivityGallery.Stage.standByWidth, height: LiveActivityGallery.Stage.standByHeight)
                .clipShape(RShape.rect(LiveActivityGallery.Stage.standByRadius))
                .environment(\.colorScheme, .dark)
                .scaleEffect(LiveActivityGallery.Stage.fit, anchor: .topLeading)
                .frame(
                    width: LiveActivityGallery.Stage.standByWidth * LiveActivityGallery.Stage.fit,
                    height: LiveActivityGallery.Stage.standByHeight * LiveActivityGallery.Stage.fit,
                    alignment: .topLeading
                )
            }
        }
        .padding(RDimension.space4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RColor.backgroundCanvas.ignoresSafeArea())
    }
}

/// Always-On, dimmed: dark colours, no animation, strokes instead of big fills.
private struct DimmedPage: View {
    var body: some View {
        VStack(spacing: RDimension.space2) {
            Caption(text: "always-on, dimmed: strokes, not fills; no animation")
            LockCard { CaptureSlip(state: LiveActivityGallery.capture(.recording)) }
            LockCard { SessionSlip(attributes: LiveActivityGallery.session, state: LiveActivityGallery.sessionState(.ready)) }
            LockCard { SessionSlip(attributes: LiveActivityGallery.session, state: LiveActivityGallery.sessionState(.playing)) }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.isLuminanceReduced, true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }
}

/// Watch Smart Stack (184 × 80.5) and CarPlay (240 × 78): the .small view, no buttons.
private struct SmallPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            Caption(text: "watch 184 × 80.5 · carplay 240 × 78 (.small, no buttons)")
            ForEach([LiveActivityGallery.Stage.watch, LiveActivityGallery.Stage.carPlay], id: \.width) { size in
                CaptureSmall(state: LiveActivityGallery.capture(.recording))
                    .frame(width: size.width, height: size.height)
                    .background(RColor.surfaceControl, in: RShape.rect(LiveActivityGallery.Stage.smallRadius))
                SessionSmall(attributes: LiveActivityGallery.session, state: LiveActivityGallery.sessionState(.ready))
                    .frame(width: size.width, height: size.height)
                    .background(RColor.surfaceControl, in: RShape.rect(LiveActivityGallery.Stage.smallRadius))
            }
        }
        .environment(\.colorScheme, .dark)
        .padding(RDimension.space4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black.ignoresSafeArea())
    }
}

/// One state after another, on the timings the live capture uses, for the film strip: compact,
/// expanded and the lock card, so recording to filed reads as one story on every surface (F281).
private struct FilmPage: View {
    let kind: LiveActivityGallery.Kind
    @State private var capture = LiveActivityGallery.capture(.recording)
    @State private var session = LiveActivityGallery.sessionState(.ready)

    var body: some View {
        Wallpaper {
            VStack(spacing: RDimension.space3) {
                switch kind {
                case .capture:
                    CompactPill { CaptureIslandLeading(state: capture) } trailing: { CaptureIslandTrailing(state: capture) }
                    ExpandedIsland {
                        CaptureIslandExpandedLeading(state: capture)
                    } trailing: {
                        CaptureIslandExpandedTrailing(state: capture)
                    } bottom: {
                        CaptureIslandExpandedBottom(state: capture)
                    }
                    LockCard { CaptureSlip(state: capture) }
                case .session:
                    CompactPill { SessionIslandLeading(state: session) } trailing: {
                        SessionIslandTrailing(attributes: LiveActivityGallery.session, state: session)
                    }
                    ExpandedIsland {
                        SessionIslandExpandedLeading(attributes: LiveActivityGallery.session, state: session)
                    } trailing: {
                        SessionIslandExpandedTrailing(attributes: LiveActivityGallery.session, state: session)
                    } bottom: {
                        SessionIslandExpandedBottom(attributes: LiveActivityGallery.session, state: session)
                    }
                    LockCard { SessionSlip(attributes: LiveActivityGallery.session, state: session) }
                }
            }
        }
        .task { await run() }
    }

    private func run() async {
        try? await Task.sleep(for: .seconds(2.5))
        switch kind {
        case .capture:
            capture = .init(phase: .processing, startedAt: capture.startedAt, length: Date().timeIntervalSince(capture.startedAt))
            try? await Task.sleep(for: .seconds(CaptureCopy.processingDwell))
            capture.phase = .filed
            capture.label = "work"
        case .session:
            session = LiveActivityGallery.sessionState(.playing)
            try? await Task.sleep(for: .seconds(2.5))
            session.phase = .listened
        }
    }
}

/// Real Live Activities from this build (the DEBUG trigger), and the capture attempt log.
private struct LivePage: View {
    @State private var log = Platform.Capture.AttemptLog.read()
    private var capture = Platform.Capture.Controller.shared

    var body: some View {
        List {
            Section("capture (real mic, real Live Activity)") {
                Button("start recording") { Task { try? await capture.begin(.inApp); refresh() } }
                Button("stop") { Task { await capture.finish(); refresh() } }
            }
            Section("session ticket (local, no push)") {
                Button("start: new session") {
                    Platform.Capture.SessionTickets.start(LiveActivityGallery.session, hook: LiveActivityGallery.hook)
                }
                Button("playing, part 2 of 4") {
                    Task { await Platform.Capture.SessionTickets.update(LiveActivityGallery.sessionState(.playing), episodeID: LiveActivityGallery.episodeID) }
                }
                Button("listened, then end") {
                    Task { await Platform.Capture.SessionTickets.finish(episodeID: LiveActivityGallery.episodeID) }
                }
                Button("end every Live Activity", role: .destructive) {
                    Task { await Platform.Capture.SessionTickets.endAll() }
                }
            }
            Section("attempts (LA0)") {
                ForEach(Array(log.reversed().enumerated()), id: \.offset) { _, attempt in
                    Text(Platform.Capture.AttemptLog.line(attempt)).font(.system(.caption, design: .monospaced))
                }
            }
        }
        .overlay(alignment: .top) { CaptureStrip() }
        .onAppear { refresh() }
        .task { await demo() }
    }

    /// `-LiveDemo capture|session`: runs the real Live Activity through its states with no mic and no
    /// taps, so the simulator's island and lock screen can be filmed (the app is sent home by the script).
    private func demo() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-LiveDemo"), arguments.indices.contains(index + 1) else { return }
        await Platform.Capture.SessionTickets.endAll()
        let pause = Duration.seconds(4)
        if arguments[index + 1] == "session" {
            let id = LiveActivityGallery.episodeID
            Platform.Capture.SessionTickets.start(LiveActivityGallery.session, hook: LiveActivityGallery.hook)
            try? await Task.sleep(for: pause)
            await Platform.Capture.SessionTickets.update(LiveActivityGallery.sessionState(.playing), episodeID: id)
            try? await Task.sleep(for: pause)
            await Platform.Capture.SessionTickets.finish(episodeID: id)
            return
        }
        let start = Date()
        var state = CaptureActivityAttributes.ContentState(phase: .recording, startedAt: start)
        guard let activity = try? Activity
            .request(
                attributes: CaptureActivityAttributes(route: "demo"),
                content: ActivityContent(state: state, staleDate: nil, relevanceScore: CaptureCopy.relevance)
            ) else { return }
        try? await Task.sleep(for: pause)
        state.phase = .processing
        state.length = Date().timeIntervalSince(start)
        await activity.update(ActivityContent(state: state, staleDate: nil, relevanceScore: CaptureCopy.relevance))
        try? await Task.sleep(for: pause)
        state.phase = .filed
        state.label = "work"
        await activity.update(ActivityContent(state: state, staleDate: nil, relevanceScore: CaptureCopy.relevance))
        try? await Task.sleep(for: .seconds(CaptureCopy.islandStamp))
        await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(CaptureCopy.linger)))
    }

    private func refresh() {
        log = Platform.Capture.AttemptLog.read()
    }
}
#endif
