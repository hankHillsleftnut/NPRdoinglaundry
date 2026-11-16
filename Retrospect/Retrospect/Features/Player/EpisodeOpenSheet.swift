//
//  EpisodeOpenSheet.swift
//  P.load-box (change 10, F113) · the episode's sheet from the moment it rises. It is the player at once: the
//  header (the title the library already shows, share, collapse), the scrubber and the transport stand in their
//  places on the sheet's own surface, and only the words are on their way. Where they will be, loading lines are
//  drawn on the sheet itself (`RLoading`: nothing for the first 400ms, then the bars, "still working" after 8s),
//  and the words replace them with the 140ms cross-fade. Nothing here paints a surface: the sheet's colour is the
//  host's (`background.raised`), so no box of another colour can show. The transport turns its buffering ring
//  while the episode is asked for, exactly as it does next while the audio loads: one unbroken wait.
//
import Observation
import SwiftUI

struct EpisodeOpenSheet: View {
    /// The rise's model; nil for the instant before the route has made it.
    let model: EpisodeSheetModel?
    /// The library's title for this episode, so the header is right before the episode answers.
    let title: String?
    /// The chevron while the episode is still on its way (after it, the sheet's own model collapses).
    let onCollapse: () -> Void

    @State private var waiting = WaitingPlayback()

    var body: some View {
        let sheet = model?.sheet
        let collapse = { Self.collapse(model: model, fallback: onCollapse) }
        PlayerSheetChrome(
            title: Self.shownTitle(loaded: sheet?.title, library: title),
            shareText: Self.shareText(loaded: sheet?.title, library: title),
            onCollapse: collapse,
            playback: sheet?.playback ?? waiting,
            partLabel: .counted,
            more: sheet.map(PlayerSheet.moreRows) ?? PlayerSheetModel.MoreItem.allCases.map(PlayerSheet.moreRow)
        ) {
            RLoading(
                isLoading: sheet == nil,
                content: {
                    if let sheet {
                        PlayerSheetWords(model: sheet, onTapLine: nil)
                    }
                },
                skeleton: { EpisodeWordsSkeleton() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // the words, the times under the track and the chapter's name arrive together on the loading rule's 140ms
        // cross-fade: nothing on the sheet moves, and nothing pops (motion-system: loading and empty)
        .rAnimation(RMotion.standard(RNumber.motionDurationFast), value: sheet != nil)
        .accessibilityAction(.escape, collapse)
        .sensoryFeedback(RHaptic.confirm, trigger: sheet?.givenVerdict)
        .playerPageTop()
        // F313: the episode's artwork (the mini-player's) blooms behind the header
        .rPlayerBloom(Self.artwork)
    }

    /// The episode's artwork, as its mini-player wears it (`MiniPlayerContent`).
    static let artwork = RArtworkRecipes.weekly

    /// The header's title: the episode's own once it has answered with one, else the library's, else none.
    static func shownTitle(loaded: String?, library: String?) -> String {
        if let loaded, !loaded.isEmpty {
            return loaded
        }
        return library ?? ""
    }

    /// What share hands on, in the sheet model's own words (`PlayerSheetModel.shareText`).
    static func shareText(loaded: String?, library: String?) -> String {
        let title = shownTitle(loaded: loaded, library: library)
        return title.isEmpty ? "retrospect" : "\(title) · retrospect"
    }

    /// The chevron always leaves: through the sheet's model once there is one (it hands the collapse on once),
    /// through the rise's model while the episode is asked for, and straight back before either exists.
    static func collapse(model: EpisodeSheetModel?, fallback: () -> Void) {
        if let sheet = model?.sheet {
            sheet.collapse()
        } else if let model {
            model.collapse()
        } else {
            fallback()
        }
    }

    /// The player the controls read while the episode is asked for: nothing loaded, waiting. The transport
    /// shows its buffering ring and the scrubber an empty track; a tap changes nothing, because there is
    /// nothing to play yet. The real player takes its place the moment the episode answers.
    @MainActor @Observable
    final class WaitingPlayback: Flows.Playback {
        let item: Flows.PlaybackItem? = nil
        let state: Flows.PlaybackState = .buffering
        let position: Double = 0
        let duration: Double? = nil
        let buffered: Double? = nil
        let currentPart: Int? = nil
        var rate: Double = 1

        func load(_: Flows.PlaybackItem) async {}
        func play() {}
        func pause() {}
        func seek(to _: Double) {}
        func skip(by _: Double) {}
    }
}

/// The words' place while they load: two paragraphs of bars on the transcript's own spacing (20 between lines'
/// groups), read once as "loading".
struct EpisodeWordsSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space5) {
            RSkeleton(bars: [nil, nil, RDimension.layoutControlsWidth - RDimension.space8], surface: .raised)
            RSkeleton(bars: [nil, RDimension.layoutControlsWidth - RDimension.space16], surface: .raised)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("loading")
        .accessibilityIdentifier("player.loading")
    }
}
