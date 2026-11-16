//
//  AppDestinations+Journal.swift
//  G0: the journal group's pages in the app route table (JR-2 today's brief, JR-4 one entry (lane 1: #233 /
//  #235)). Only this group builds them, and only this file lists them: build a page in `page(for:in:)` /
//  `sheet(for:in:)` (data from the environment, as in the launcher) and remove its kind from `notBuilt` in
//  the same change. AppRouteTableTests fails a kind that is built and still listed, or listed nowhere. The
//  pages themselves live in JournalV2 (Features/Entries).
//
//  DEMO.app.b: JR-4 is pushed from any stack (the drawer's rows, GL-2's "your words") on `\.entriesData`,
//  in the app's cut (EntryCapabilities.cut); JR-2 rises over the shell (the brief card) on
//  `\.briefSheetSource`, and its collapse goes back down (SCREEN-MAP row 52; no mini-player: not drawn).
//
import SwiftUI

extension EnvironmentValues {
    /// The entries JR-3 and JR-4 read, for pages opened from any stack (the demo's sample).
    @Entry var entriesData: (any EntriesData)?
    /// What JR-2 plays and shows when the brief card raises it (the demo's sample player and brief).
    @Entry var briefSheetSource: BriefSheetSource?
}

/// JR-2's player and words, from the host.
struct BriefSheetSource {
    let playback: any Flows.Playback
    let content: BriefSheetContent
}

extension AppDestinations {
    enum Journal: AppDestinationGroup {
        static let group = AppRouteGroup.journal

        static func page(for route: AppRoute, in context: AppRouteContext) -> AnyView? {
            guard case let .entry(id) = route else { return nil }
            return AnyView(EntryRoutePage(id: id, context: context))
        }

        static func sheet(for sheet: AppSheet, in context: AppRouteContext) -> AnyView? {
            guard case let .brief(id) = sheet else { return nil }
            return AnyView(BriefRouteSheet(id: id, context: context))
        }

        static let notBuilt: Set<AppRoute.Kind> = []
        static let sheetsNotBuilt: Set<AppSheet.Kind> = []

        /// F313: the brief opens as the full-screen player, the same presentation as an episode.
        static func detent(for _: AppSheet) -> RSheetDetent {
            .player
        }
    }
}

/// JR-4 on the environment's entries; back pops it. Without the entries it is the canvas.
private struct EntryRoutePage: View {
    let id: String
    let context: AppRouteContext
    @Environment(\.entriesData) private var data

    var body: some View {
        Group {
            if let data {
                EntryScreen(id: id, data: data, back: context.back)
            } else {
                RColor.backgroundCanvas.ignoresSafeArea()
            }
        }
        .rPushedPage()
    }
}

/// JR-2 on the environment's player and brief, built once per rise; the collapse closes the sheet. Outside the demo
/// there is no injected source: the sheet then opens on the brief asked for (the podcasts card's lead, Founder 5 Nov)
/// and plays it through the one player. Today's ready brief is the journal's slot, the same one the journal card plays;
/// any other day's is fetched by its id (U7), with the skeleton showing while it comes. With no id it opens on today's
/// ready brief. Anything that can't be shown (no player, a brief that isn't there or fails to load) closes the sheet,
/// never a blank one.
private struct BriefRouteSheet: View {
    let id: String?
    let context: AppRouteContext
    @Environment(\.briefSheetSource) private var source
    @Environment(\.playback) private var playback
    @Environment(Platform.AppEnvironment.self) private var platform: Platform.AppEnvironment?
    @State private var model: BriefSheetModel?

    var body: some View {
        if let model {
            BriefSheet(model: model)
                .briefPlayerPage()
        } else {
            // a quick open shows nothing new (RLoading's delay); a slow one the brief's bars, never a blank sheet
            RLoading(isLoading: true) {
                EmptyView()
            } skeleton: {
                RSkeleton(bars: [RDimension.layoutControlsWidth - RDimension.space16, nil, nil, nil, RDimension.layoutControlsWidth - RDimension.space8])
                    .padding(.top, RDimension.space6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(RColor.backgroundCanvas)
            .accessibilityIdentifier("brief.loading")
            .task {
                if let source {
                    model = BriefSheetModel(playback: source.playback, content: source.content, onCollapse: context.back)
                } else if let live = await liveModel() {
                    model = live
                } else if !Task.isCancelled {
                    context.back()
                }
            }
        }
    }

    private func liveModel() async -> BriefSheetModel? {
        guard let playback, let data = platform?.journalData else { return nil }
        if let id {
            // today's slot when it is the one asked for (no fetch); any other brief by its id
            if case let .loaded(.ready(today)) = data.brief, today.id == id {
                return await open(today, headline: "today's brief", on: playback)
            }
            guard let brief = try? await data.brief(id: id), !Task.isCancelled else { return nil }
            let today = await data.repository.localDay()
            return await open(brief, headline: Self.headline(for: brief, today: today), on: playback)
        }
        if case .loading = data.brief {
            await data.load()
        }
        guard case let .loaded(.ready(today)) = data.brief, !Task.isCancelled else { return nil }
        return await open(today, headline: "today's brief", on: playback)
    }

    private func open(_ brief: Flows.Journal.Brief, headline: String, on playback: any Flows.Playback) async -> BriefSheetModel {
        if playback.item?.id != brief.id, let audio = brief.audio {
            await playback.load(JournalViewModel.item(for: brief, audio: audio))
            playback.play()
        }
        return BriefSheetModel(
            playback: playback, content: BriefSheetContent(brief: brief), itemID: brief.id,
            headline: headline, hasAudio: brief.audio != nil, onCollapse: context.back
        )
    }

    /// The header: "today's brief" on the person's own day, "your brief" for any other day's.
    static func headline(for brief: Flows.Journal.Brief, today: String) -> String {
        brief.date == today ? "today's brief" : "your brief"
    }
}
