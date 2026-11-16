//
//  AppDestinations+Podcasts.swift
//  G0: the podcasts group's pages in the app route table (PC-2 the player on an episode, PC-3 why this is
//  here (lane 2: #227 / #236)). Only this group builds them, and only this file lists them: build a page in
//  `page(for:in:)` / `sheet(for:in:)` (data from the environment, as in the launcher) and remove its kind
//  from `notBuilt` in the same change. AppRouteTableTests fails a kind that is built and still listed, or
//  listed nowhere. The pages themselves live in Features/Podcasts and Features/Player.
//  Features/Player is core (the tease plays there in the release flow), so it may not name the table:
//  PC-2's transcript line gets its PC-3 opener as a plain closure from the dark wrapper built here.
//
import SwiftUI

extension AppDestinations {
    enum Podcasts: AppDestinationGroup {
        static let group = AppRouteGroup.podcasts

        static func page(for _: AppRoute, in _: AppRouteContext) -> AnyView? {
            nil
        }

        static func sheet(for sheet: AppSheet, in context: AppRouteContext) -> AnyView? {
            guard case let .episode(id) = sheet else { return nil }
            return AnyView(EpisodeRouteSheet(id: id, context: context))
        }

        static let notBuilt: Set<AppRoute.Kind> = [.whyThisIsHere]
        static let sheetsNotBuilt: Set<AppSheet.Kind> = []

        static func detent(for _: AppSheet) -> RSheetDetent {
            .page
        }

        /// F317: the player stands in place and its content fades in.
        static func arrival(for _: AppSheet) -> RSheetArrival {
            .inPlace
        }
    }
}

/// PC-2 on the person's library and player (PC.live.player), built once per rise: it asks for the episode, shows its
/// words and plays; the collapse goes back down. With no seam behind it the sheet closes at once (never a blank
/// sheet). Lines stay plain text: PC-3 is not built.
private struct EpisodeRouteSheet: View {
    let id: String
    let context: AppRouteContext
    @Environment(\.podcastsData) private var podcasts
    @Environment(\.playback) private var playback
    @Environment(Platform.AppEnvironment.self) private var platform: Platform.AppEnvironment?
    /// The rise's model, made with the sheet's first frame (F317), not after it.
    @State private var rise = Rise()

    /// Not observed: it is filled while the first frame is built, so that frame already has the model.
    @MainActor
    private final class Rise {
        var model: EpisodeSheetModel?
    }

    var body: some View {
        // F317: the model exists on the first frame. An episode the player already holds (or whose words were
        // kept) shows its words at once; before, the model was made in a task after the sheet had appeared, so
        // the sheet rose without its words and they popped in a few frames later.
        let model = readyModel()
        // the player from the first frame, on the sheet's own surface; words still to fetch arrive into it (P.load-box)
        EpisodeOpenSheet(model: model, title: podcasts.flatMap { Self.title(of: id, in: $0.state.library) }, onCollapse: context.back)
            .task {
                guard let model else {
                    context.back()
                    return
                }
                await model.load()
            }
    }

    private func readyModel() -> EpisodeSheetModel? {
        if let made = rise.model {
            return made
        }
        guard let podcasts, let playback else { return nil }
        let made = EpisodeSheetModel(
            episodeID: id, title: Self.title(of: id, in: podcasts.state.library),
            podcasts: podcasts, playback: playback, onCollapse: context.back,
            feedback: { [platform, id] verdict in
                // signed out: no person, nothing to send (and the shell is gone)
                guard let outbox = platform?.person?.outbox else { return }
                Task { _ = try? await outbox.enqueueEpisodeFeedback(episodeID: id, verdict: verdict) }
            }
        )
        made.prepare()
        rise.model = made
        return made
    }

    /// The shown library's title for `id`, so a failed open still has a name.
    private static func title(of id: String, in library: Flows.Podcasts.Library?) -> String? {
        guard let library else { return nil }
        if let hero = library.hero, hero.id == id {
            return hero.title
        }
        for case let .episode(summary) in library.items where summary.id == id {
            return summary.title
        }
        return nil
    }
}
