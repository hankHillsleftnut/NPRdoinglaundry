//
//  BriefSheetModel.swift
//  V2.journal J3, JR-2 today's brief (Paper 1FMG-0, key states GLG-0): the brief opened from the
//  journal's card as a player sheet. In place of the transcript it shows the part playing now
//  (raised: "playing now" · "1 of 3", the part, why it is here, where it came from) and the parts
//  still to come ("next"); played, the last part with "played" and nothing next; a quiet day, one
//  inky line and how short today's brief is. Everything is read from the one player
//  (`Flows.Playback`), so the card follows the audio as it moves between parts.
//  Dark (plan-v2 §1): reachable only from the launcher, on sample data.
//
import Foundation
import Observation

/// What today's brief says about itself, beyond the audio: per part, the words the card shows.
struct BriefSheetContent: Hashable, Sendable {
    struct Part: Hashable, Sendable {
        /// The part as the card names it ("the fundraise article you sent").
        let title: String
        /// "here for your goal: raise the seed" (contract 02 §3 `why`); nil hides the line.
        let why: String?
        /// "from the link you sent yesterday, 9:14": where the part came from; nil hides the line.
        /// Plain text: the destination isn't drawn (SCREEN-MAP row 53), so it is not a button.
        let source: String?
        /// What the part says, all of it, so the card reads along with the audio (F68). The title is only its
        /// first sentence, which is what the "next" rows name.
        let text: String

        init(title: String, why: String?, source: String?, text: String? = nil) {
            self.title = title
            self.why = why
            self.source = source
            self.text = text ?? title
        }
    }

    enum Kind: Hashable, Sendable {
        case brief(parts: [Part])
        /// A quiet day: Retro's one line and a note on the brief's length (GQ9-0).
        case quiet(line: String, note: String)
    }

    let kind: Kind
}

@MainActor @Observable
final class BriefSheetModel {
    /// The now card's label: the part playing (paused, it stays the part playing: GLN-0), or the
    /// last part once the brief has played (GNY-0).
    enum NowLabel: Equatable {
        case playingNow
        case played

        var words: String {
            switch self {
            case .playingNow: "playing now"
            case .played: "played"
            }
        }
    }

    let playback: any Flows.Playback
    let content: BriefSheetContent
    /// The brief these words belong to (`Flows.PlaybackItem.id`): once the one player moves on to
    /// something else, the card shows nothing rather than the wrong part.
    let itemID: String?
    /// The brief's headline, kept with its words: the header never shows another item's title.
    let headline: String
    let hasAudio: Bool
    @ObservationIgnored private let onCollapse: () -> Void
    /// The collapse is handed over once; a second tap while the sheet leaves does nothing.
    private(set) var hasCollapsed = false

    init(
        playback: any Flows.Playback, content: BriefSheetContent, itemID: String? = nil,
        headline: String? = nil, hasAudio: Bool = true, onCollapse: @escaping () -> Void
    ) {
        self.playback = playback
        self.content = content
        self.itemID = itemID ?? playback.item?.id
        self.headline = headline ?? playback.item?.title ?? ""
        self.hasAudio = hasAudio
        self.onCollapse = onCollapse
    }

    /// The header's line: the brief's headline, read from the player's item.
    var title: String {
        headline
    }

    /// What share hands the system share sheet (founder Q3 = B: a line of text).
    var shareText: String {
        title.isEmpty ? "retrospect" : "\(title) · retrospect"
    }

    var parts: [BriefSheetContent.Part] {
        if case let .brief(parts) = content.kind {
            return parts
        }
        return []
    }

    var isQuiet: Bool {
        if case .quiet = content.kind {
            return true
        }
        return false
    }

    /// The player is on this brief (never the wrong part, like the transcript's lit line).
    var isThisBrief: Bool {
        itemID != nil && playback.item?.id == itemID
    }

    var showsWords: Bool {
        !hasAudio || isThisBrief
    }

    var canControlPlayback: Bool {
        hasAudio && isThisBrief
    }

    var hasPlayed: Bool {
        canControlPlayback && playback.state == .ended
    }

    /// The part the card shows, as a position in `parts`: the player's part (its id, found among the
    /// item's parts), clamped to the parts the brief has; the last part once the brief has played;
    /// nil when the player is on something else.
    var currentIndex: Int? {
        guard showsWords, !parts.isEmpty else { return nil }
        guard hasAudio else { return 0 }
        if hasPlayed {
            return parts.count - 1
        }
        let position = playback.currentPart.flatMap { id in playback.item?.parts.firstIndex { $0.id == id } } ?? 0
        return min(max(position, 0), parts.count - 1)
    }

    /// F312: the part the reading text lights, as the player's transcript lights its line: the part being read
    /// (paused, it stays lit); none once the brief has played or when it has no audio, so every part rests readable.
    var readingIndex: Int? {
        canControlPlayback && !hasPlayed ? currentIndex : nil
    }

    var now: BriefSheetContent.Part? {
        currentIndex.map { parts[$0] }
    }

    var nowLabel: NowLabel {
        hasPlayed ? .played : .playingNow
    }

    /// "1 of 3".
    var place: String {
        "\((currentIndex ?? 0) + 1) of \(parts.count)"
    }

    /// The parts after the one playing, with their numbers ("2 · four meetings before noon");
    /// nothing once the brief has played (GNY-0).
    var next: [NextPart] {
        guard !hasPlayed, let currentIndex, currentIndex + 1 < parts.count else { return [] }
        return (currentIndex + 1 ..< parts.count).map { NextPart(number: $0 + 1, part: parts[$0]) }
    }

    /// One row of "next": the part's number in the brief and its words.
    struct NextPart: Identifiable, Equatable {
        let number: Int
        let part: BriefSheetContent.Part

        var id: Int {
            number
        }
    }

    /// The chevron-down: the sheet goes back to the journal, once (SCREEN-MAP row 52).
    func collapse() {
        guard !hasCollapsed else { return }
        hasCollapsed = true
        onCollapse()
    }
}
