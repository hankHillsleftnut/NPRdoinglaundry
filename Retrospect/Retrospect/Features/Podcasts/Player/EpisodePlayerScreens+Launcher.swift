//
//  EpisodePlayerScreens+Launcher.swift
//  V2.podcasts.c: PC-2, the player sheet in episode mode (Paper 1FV9-0), opened with
//  `-Screen PC-2 -State <state> -Data sample`. The same `PlayerSheet` as ON-11 on the sample weekly
//  episode: the scrubber counts the chapter ("2 of 4 · the river", PCD-12) and a tap on a line asks
//  for why this is here (SCREEN-MAP row 76). PC-3 and the mini-player land in V2.podcasts.d; until
//  then the collapse and a line tap show a quiet stand-in line, like the player launcher's. Dark:
//  registered from `PodcastsScreens` and nowhere in the release root.
//
#if DEBUG
import Observation
import SwiftUI

/// PC-2's launcher states: Paper draws it playing only (founder 27 Oct: key drawn states only; paused,
/// ended, couldn't load and offline are undrawn, not built). `playing` runs from 4:12 on the real clock;
/// `playing-still` is the frame compared with Paper (4:12, held still until pause and play).
enum EpisodePlayerScenario: String, CaseIterable {
    case playing
    case playingStill = "playing-still"

    var playback: Flows.PlaybackScenario {
        switch self {
        case .playing: .weeklyEpisode
        case .playingStill: .weeklyEpisodeStill
        }
    }
}

extension ScreenRegistry {
    static let podcastsPlayerScreens: [LaunchableScreen] = [
        LaunchableScreen(id: "PC-2", states: EpisodePlayerScenario.allCases.map(\.rawValue) + EpisodeOpenPace.allCases.map(\.rawValue)) { arguments in
            if let pace = EpisodeOpenPace(rawValue: arguments.state) {
                return AnyView(EpisodeOpenLaunch(pace: pace))
            }
            return AnyView(EpisodePlayerLaunch(scenario: EpisodePlayerScenario(rawValue: arguments.state) ?? .playingStill))
        },
    ]
}

/// Where PC-2 hands off to, in the order the launcher records it.
enum EpisodePlayerExit: Equatable {
    /// The chevron-down: the mini-player above the tabs (row 82, V2.podcasts.d).
    case collapsed
    /// A line was tapped: why this is here (row 76, PC-3).
    case whyThisIsHere(line: Int)

    /// The stand-in line the launcher shows until d mounts the real destination.
    var standIn: String {
        switch self {
        case .collapsed: "collapsed · the mini-player comes next"
        case let .whyThisIsHere(line): "why this is here · line \(line + 1)"
        }
    }
}

/// PC-2's sheet on the sample player, standing on the underlay like ON-11's.
struct EpisodePlayerLaunch: View {
    let scenario: EpisodePlayerScenario
    @State private var model: PlayerSheetModel?
    @State private var exit: EpisodePlayerExit?

    var body: some View {
        if let exit {
            VStack(spacing: RDimension.space4) {
                Text(exit.standIn)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textSecondary)
                    .accessibilityIdentifier("pc2.exit")
                // back to the same sheet, where it was (the stand-in is a dead end otherwise)
                RButton(title: "back to the player", variant: .secondary) { backToThePlayer() }
                    .fixedSize()
                    .accessibilityIdentifier("pc2.exit.back")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RColor.backgroundCanvas)
        } else if let model {
            PlayerSheetScreen {
                PlayerSheet(model: model, partLabel: .counted) { line in
                    // nothing plays behind the stand-in
                    model.playback.pause()
                    exit = .whyThisIsHere(line: line)
                }
            }
        } else {
            RColor.backgroundUnderlay
                .ignoresSafeArea()
                .onAppear { model = sheetModel(SamplePlayback(scenario: scenario.playback, clock: ContinuousClock())) }
        }
    }

    /// The sheet's model on `playback`; its collapse pauses the player and shows the stand-in.
    private func sheetModel(_ playback: any Flows.Playback) -> PlayerSheetModel {
        PlayerSheetModel(playback: playback, transcript: SampleEpisodeTranscript.weekly) {
            playback.pause()
            exit = .collapsed
        }
    }

    /// Back to the same player where it stopped. A sheet model hands its collapse over once, so after a
    /// collapse a fresh model wraps the same player and the chevron works again.
    private func backToThePlayer() {
        if exit == .collapsed, let model {
            self.model = sheetModel(model.playback)
        }
        exit = nil
    }
}

// MARK: - Opening (P.load-box)

/// PC-2 rising over the library the way the app opens it (the shell's sheet host, the page detent), on a
/// sample episode that takes a while to answer: `opening` answers after 1.6s (the loading lines show),
/// `opening-fast` after 0.2s (under the 400ms rule: no loading lines at all), `loading` never answers
/// (the held loading frame; "still working" after 8s). Filmed for the open → loading → content strip.
enum EpisodeOpenPace: String, CaseIterable {
    case opening
    case openingFast = "opening-fast"
    case loading
    /// F317: the player already holds the episode (the mini-player's tap), so its words are on the first frame.
    case attached

    /// How long the sample episode takes to answer; nil never answers.
    var answersAfter: Duration? {
        switch self {
        case .opening: .milliseconds(1600)
        case .openingFast, .attached: .milliseconds(200)
        case .loading: nil
        }
    }
}

/// The sample library with one episode that answers late.
@MainActor
@Observable
final class SlowSamplePodcasts: Flows.PodcastsData {
    let state: Flows.Podcasts.LibraryState = SamplePodcastsData.state(for: .rest)
    private let answersAfter: Duration?

    init(answersAfter: Duration?) {
        self.answersAfter = answersAfter
    }

    func library() async -> Flows.Podcasts.LibraryState { state }
    func refresh() async {}

    func episode(id _: String) async -> Result<Flows.Podcasts.Episode, Flows.Failure> {
        guard let answersAfter else {
            // never answers: held until the launch goes away
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
            }
            return .failure(Flows.Failure(.unknown))
        }
        try? await Task.sleep(for: answersAfter)
        return .success(Self.weekly)
    }

    /// The sample weekly episode (PC-2's item and Paper's five lines) in the server's shape.
    static var weekly: Flows.Podcasts.Episode {
        let item = SamplePlayback.item(for: .weeklyEpisode)
        return Flows.Podcasts.Episode(
            id: item.id, kind: .weekly, number: 3, title: item.title, about: nil, durationSeconds: item.durationSeconds ?? 0,
            timing: .measured, createdAt: .distantPast, coversFrom: nil, coversTo: nil, hasAudio: true, madeFrom: [],
            chapters: item.parts.map { .init(index: $0.id, title: $0.title ?? "", startSeconds: $0.startSeconds, claimId: nil) },
            lines: SampleEpisodeTranscript.weekly.lines.map {
                .init(index: $0.id, text: $0.text, chapterIndex: -1, startSeconds: $0.startSeconds, register: .craft, claimId: nil)
            },
            description: nil, claims: [], audio: nil, feedback: nil
        )
    }
}

/// The library, then the episode's sheet rising over it by itself (so a recording needs no tap), loading and playing.
struct EpisodeOpenLaunch: View {
    let pace: EpisodeOpenPace
    @State private var open = false
    @State private var podcasts: SlowSamplePodcasts
    @State private var playback: SamplePlayback

    init(pace: EpisodeOpenPace) {
        self.pace = pace
        _podcasts = State(initialValue: SlowSamplePodcasts(answersAfter: pace.answersAfter))
        _playback = State(initialValue: SamplePlayback(scenario: pace == .attached ? .weeklyEpisodeStill : .briefPaused, clock: ContinuousClock()))
        if pace == .attached {
            // opened before, as it is when the mini-player is tapped: its words were kept
            EpisodeSheetModel.keepForLaunch(SlowSamplePodcasts.weekly.transcript)
        }
    }

    var body: some View {
        RSheetHost {
            PodcastsPage(model: PodcastsModel(data: podcasts, words: SamplePodcastsData.words))
                .rSheet(isPresented: $open, detent: .page, arrival: .inPlace) {
                    EpisodeOpenLaunchSheet(podcasts: podcasts, playback: playback) { open = false }
                }
        }
        .task {
            // a beat on the library first, so the film shows where the sheet comes from
            try? await Task.sleep(for: .seconds(1))
            open = true
        }
    }
}

/// The sheet's own state lives inside the sheet, as the app's route keeps it (`EpisodeRouteSheet`).
private struct EpisodeOpenLaunchSheet: View {
    let podcasts: SlowSamplePodcasts
    let playback: SamplePlayback
    let onCollapse: () -> Void
    @State private var rise = Rise()

    @MainActor
    private final class Rise {
        var model: EpisodeSheetModel?
    }

    private static var title: String {
        SamplePlayback.item(for: .weeklyEpisode).title
    }

    var body: some View {
        // as the route does (F317): the model is made with the first frame, and what is already here shows at once
        let model = readyModel()
        EpisodeOpenSheet(model: model, title: Self.title, onCollapse: onCollapse)
            .task { await model.load() }
    }

    private func readyModel() -> EpisodeSheetModel {
        if let made = rise.model {
            return made
        }
        let made = EpisodeSheetModel(
            episodeID: SamplePlayback.weeklyEpisodeID, title: Self.title, podcasts: podcasts, playback: playback, onCollapse: onCollapse
        )
        made.prepare()
        rise.model = made
        return made
    }
}

#Preview("PC-2 · opening") { EpisodeOpenLaunch(pace: .opening) }
#Preview("PC-2 · loading") { EpisodeOpenLaunch(pace: .loading) }
#Preview("PC-2 · as drawn") { EpisodePlayerLaunch(scenario: .playingStill) }
#endif
