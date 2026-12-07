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
    /// S5 B (the demo's `-DemoBriefOpen B`): the play button pulses once when the sheet opens paused. Off by default.
    var pulsesPlay = false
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

        /// F317: the words of a brief the player holds (its parts), as the sheet shows them, with no request.
        static func briefContent(of item: Flows.PlaybackItem) -> BriefSheetContent {
            BriefSheetContent(kind: .brief(parts: item.parts.map { part in
                BriefSheetContent.Part(title: part.title ?? BriefSheetContent.title(of: part.text), why: nil, source: nil, text: part.text)
            }))
        }

        /// F346: the brief rises as a card page, the same card as the player.
        static func detent(for _: AppSheet) -> RSheetDetent {
            .card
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
    /// F317: the brief that is already on the phone, made with the sheet's first frame.
    @State private var rise = Rise()

    /// Not observed: it is filled while the first frame is built, so that frame already has the brief.
    @MainActor
    private final class Rise {
        var tried = false
        var model: BriefSheetModel?
        /// The brief whose audio the player still has to take, once the sheet is up.
        var toPlay: Flows.Journal.Brief?
    }

    /// The brief last opened here and its headline, so opening it again (the mini-player's tap) needs no request.
    @MainActor private static var kept: (brief: Flows.Journal.Brief, headline: String)?

    var body: some View {
        // F317: a brief that is already here (the demo's, today's, the one last opened, the one in the player) is
        // on the sheet's first frame. Before, every open made its model in a task after the sheet had appeared,
        // and waited for the audio to load first: the sheet stood blank for about 300 ms, then the words popped in.
        if let model = model ?? readyModel() {
            BriefSheet(model: model, pulsesPlay: source?.pulsesPlay ?? false)
                .task { await playKept() }
        } else {
            // a quick open shows nothing new (RLoading's delay); a slow one the brief's bars, never a blank sheet
            RLoading(isLoading: true) {
                EmptyView()
            } skeleton: {
                // F514: on the sheet's own surface, like the episode sheet (P.load-box). It used to paint
                // background.canvas here, a darker box inside the sheet's margins that the bars ran into.
                RSkeleton(
                    bars: [RDimension.layoutControlsWidth - RDimension.space16, nil, nil, nil, RDimension.layoutControlsWidth - RDimension.space8],
                    surface: .raised
                )
                .padding(.top, RDimension.space6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityIdentifier("brief.loading")
            .task {
                // a brief that has to be fetched: its words go up the moment they are here, then its audio loads
                if let fetched = await fetch(), let playback {
                    // the sheet's own task loads it (`playKept`): this one ends with the loading lines
                    rise.toPlay = fetched.brief
                    model = Self.sheetModel(fetched.brief, headline: fetched.headline, on: playback, back: context.back)
                } else if !Task.isCancelled {
                    context.back()
                }
            }
        }
    }

    /// The model for a brief that needs no request, made once, with the first frame.
    private func readyModel() -> BriefSheetModel? {
        guard !rise.tried else { return rise.model }
        rise.tried = true
        if let source {
            rise.model = BriefSheetModel(playback: source.playback, content: source.content, onCollapse: context.back)
            return rise.model
        }
        guard let playback else { return nil }
        if case let .loaded(.ready(today)) = platform?.journalData?.brief, id == nil || today.id == id {
            // today's slot, the one the journal's card plays
            rise.model = Self.sheetModel(today, headline: "today's brief", on: playback, back: context.back)
            rise.toPlay = today
        } else if let kept = Self.kept, kept.brief.id == id {
            rise.model = Self.sheetModel(kept.brief, headline: kept.headline, on: playback, back: context.back)
            rise.toPlay = kept.brief
        } else if let item = playback.item, item.kind == .brief, item.id == id {
            // the player holds it (the mini-player's tap): its parts are the brief's words
            rise.model = BriefSheetModel(
                playback: playback, content: AppDestinations.Journal.briefContent(of: item), itemID: item.id,
                headline: "your brief", hasAudio: true, onCollapse: context.back
            )
        }
        return rise.model
    }

    /// Once the sheet is up: the player takes the brief's audio, unless it already holds it.
    private func playKept() async {
        guard let brief = rise.toPlay, let playback else { return }
        rise.toPlay = nil
        await Self.play(brief, on: playback)
    }

    /// A brief that is not on the phone: another day's by its id, or today's while it is still loading.
    private func fetch() async -> (brief: Flows.Journal.Brief, headline: String)? {
        guard playback != nil, let data = platform?.journalData else { return nil }
        if let id {
            guard let brief = try? await data.brief(id: id), !Task.isCancelled else { return nil }
            let today = await data.repository.localDay()
            return (brief, Self.headline(for: brief, today: today))
        }
        if case .loading = data.brief {
            await data.load()
        }
        guard case let .loaded(.ready(today)) = data.brief, !Task.isCancelled else { return nil }
        return (today, "today's brief")
    }

    private static func sheetModel(
        _ brief: Flows.Journal.Brief, headline: String, on playback: any Flows.Playback, back: @escaping () -> Void
    ) -> BriefSheetModel {
        kept = (brief, headline)
        return BriefSheetModel(
            playback: playback, content: BriefSheetContent(brief: brief), itemID: brief.id,
            headline: headline, hasAudio: brief.audio != nil, onCollapse: back
        )
    }

    private static func play(_ brief: Flows.Journal.Brief, on playback: any Flows.Playback) async {
        guard playback.item?.id != brief.id, let audio = brief.audio else { return }
        await playback.load(JournalViewModel.item(for: brief, audio: audio))
        playback.play()
    }

    /// The header: "today's brief" on the person's own day, "your brief" for any other day's.
    static func headline(for brief: Flows.Journal.Brief, today: String) -> String {
        brief.date == today ? "today's brief" : "your brief"
    }
}
