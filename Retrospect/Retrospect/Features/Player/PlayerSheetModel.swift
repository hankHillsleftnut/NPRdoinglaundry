//
//  PlayerSheetModel.swift
//  PS.sheet.a: the player sheet's decisions, apart from the view so they can be tested (Paper ON-11
//  26NO-0, the same sheet as PC-2 1FV9-0). It reads one player through `Flows.Playback` and the
//  episode's lines through `Flows.Transcript`, says what state the sheet is in and which line is being
//  read, and hands the collapse to whoever showed the sheet, once. Nothing here plays on its own yet
//  (autoplay is PS.sheet.c), follows the time with motion (PS.sheet.b) or logs anything.
//
import Foundation
import Observation

@MainActor @Observable
final class PlayerSheetModel {
    /// What the sheet is showing, from the player's state alone.
    enum State: Equatable {
        /// Nothing loaded yet, or waiting for audio.
        case waiting
        case playing
        case paused
        /// Played to the end: the last line stays lit.
        case ended
        /// The audio couldn't be loaded (the transport says so and offers retry).
        case failed
        /// Offline and not on the phone (the transport says so).
        case offline

        init(_ playback: Flows.PlaybackState) {
            switch playback {
            case .idle, .buffering: self = .waiting
            case .playing: self = .playing
            case .paused: self = .paused
            case .ended: self = .ended
            case .failed: self = .failed
            case .offline: self = .offline
            }
        }
    }

    /// The "…" menu's rows (build note 20 Oct: "chapters ›, download"). Founder Q2 = B (26 Oct): drawn
    /// ahead of their destinations, so choosing one only closes the menu, and VoiceOver hears
    /// `notAvailableYet`.
    enum MoreItem: String, CaseIterable {
        case chapters, download

        var title: String {
            rawValue
        }

        var symbol: String {
            switch self {
            case .chapters: "list.bullet"
            case .download: "arrow.down.circle"
            }
        }

        /// Chapters pushes a list (the build note's "›"); download acts in place.
        var opensMore: Bool {
            self == .chapters
        }
    }

    /// PC.feedback: the two verdict rows the live sheet puts first in the "…" menu (only when `feedback` is given).
    enum FeedbackItem: String, CaseIterable {
        case moreLikeThis = "more like this"
        case lessLikeThis = "less like this"

        var title: String {
            rawValue
        }

        var symbol: String {
            switch self {
            case .moreLikeThis: "hand.thumbsup"
            case .lessLikeThis: "hand.thumbsdown"
            }
        }

        var verdict: Backend.Podcasts.FeedbackVerdict {
            switch self {
            case .moreLikeThis: .more
            case .lessLikeThis: .less
            }
        }
    }

    /// A row of the "…" menu, in the order drawn.
    enum MenuItem: Hashable {
        case feedback(FeedbackItem)
        case more(MoreItem)
    }

    /// What VoiceOver adds to anything drawn before its destination exists.
    static let notAvailableYet = "not available yet"

    let playback: any Flows.Playback
    private(set) var transcript: Flows.Transcript
    @ObservationIgnored private let onCollapse: () -> Void
    /// The collapse is handed over once; a second tap while the sheet leaves does nothing.
    private(set) var hasCollapsed = false
    /// PC.feedback: where a verdict tap goes; nil (the tease, the launcher) keeps the menu exactly as it was.
    @ObservationIgnored private let feedback: ((Backend.Podcasts.FeedbackVerdict) -> Void)?
    /// The verdict the person gave on this sheet, the latest one.
    private(set) var givenVerdict: Backend.Podcasts.FeedbackVerdict?

    init(
        playback: any Flows.Playback, transcript: Flows.Transcript, onCollapse: @escaping () -> Void,
        feedback: ((Backend.Podcasts.FeedbackVerdict) -> Void)? = nil
    ) {
        self.playback = playback
        self.transcript = transcript
        self.onCollapse = onCollapse
        self.feedback = feedback
    }

    /// Audio can recover after the episode's first request failed; keep the same sheet and its decisions.
    func updateTranscript(_ transcript: Flows.Transcript) {
        guard transcript.itemID == self.transcript.itemID else { return }
        self.transcript = transcript
    }

    /// The "…" menu's rows: the two verdicts first when feedback is wired, then chapters and download.
    var menuItems: [MenuItem] {
        (feedback == nil ? [] : FeedbackItem.allCases.map(MenuItem.feedback)) + MoreItem.allCases.map(MenuItem.more)
    }

    /// A changed verdict is handed on once; repeating the current choice queues nothing.
    /// Nothing happens without a `feedback` closure.
    func give(_ verdict: Backend.Podcasts.FeedbackVerdict) {
        guard let feedback, verdict != givenVerdict else { return }
        givenVerdict = verdict
        feedback(verdict)
    }

    /// The header's line: the episode's title (26PP-0), read live so a late `load(_:)` still fills it.
    var title: String {
        playback.item?.title ?? ""
    }

    /// The chapter being read, found by the part's id (`currentPart` is an id, not a position), or nil
    /// when there is no real chapter name: the episode's title is already the header, never shown twice.
    var readingTitle: String? {
        guard let item = playback.item, let id = playback.currentPart,
              let chapter = item.parts.first(where: { $0.id == id })?.title,
              !chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return chapter
    }

    /// What share hands the system share sheet (founder Q3 = B: a line of text until episodes have links).
    var shareText: String {
        title.isEmpty ? "retrospect" : "\(title) · retrospect"
    }

    var state: State {
        State(playback.state)
    }

    /// The line being read now: dark (`text.primary`); every other line is dim (founder c-lsyb3w).
    /// Nil (nothing lit) when the player has moved on to another item than these lines' episode, or
    /// when the lines aren't timed: never the wrong line.
    var currentLine: Int? {
        guard playback.item?.id == transcript.itemID else { return nil }
        return transcript.lineIndex(at: playback.position)
    }

    /// The chevron-down (26PH-0): the sheet goes, once. In the first run the sample flow raises the
    /// paywall early (row 39, `teaseEnded`); elsewhere the host only takes the sheet back.
    func collapse() {
        guard !hasCollapsed else { return }
        hasCollapsed = true
        onCollapse()
    }
}
