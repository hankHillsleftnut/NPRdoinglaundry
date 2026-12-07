//
//  DemoSamples.swift
//  DEMO.app.b: the demo's composition root. One instance of each group's existing sample per signed-in
//  session, handed to the pages through the environment the app route table reads (G0: "data from the
//  environment, as in the launcher"), so a page opened from another group's stack reads the same seam as
//  the page in its own tab, exactly as the live per-person stack will (AppEnvironment). A sign-out ends
//  the session and the next one builds new samples: nothing from the last session shows after AC-1.
//  No sample is copied or changed here; each comes from its group's Sample folder.
//
#if DEBUG
import SwiftUI

@MainActor
@Observable
final class DemoSamples {
    /// JR-1's thread and brief card.
    let journal = SampleJournalData(scenario: .full)
    /// JR-3 all entries and JR-4 one entry.
    let entries = SampleEntriesData(scenario: .rest)
    /// GL-1 and GL-2.
    let goals = SampleGoals()
    /// YO-1 … YO-5.
    let you = SampleYou()
    /// ST-1 … ST-8.
    let settings = SampleSettings()
    /// ST-9's sign-out (AC-2): nothing unsent, so it signs out at once; the demo hears `.done`.
    let signOut = SampleSignOutFlow(unsent: 0)
    /// EX-1: the shared item (the sample records the save; it doesn't write into the journal, DM-3).
    let share = SampleShare()
    /// JR-2: the brief on the sample player, as the brief lane's launcher plays it (S5: `-DemoBriefOpen` picks how
    /// it rests; today's still at 00:48 by default).
    let brief: BriefSheetSource
    /// S5: how a tap on the brief card opens the player (`-DemoBriefOpen today|A|B`).
    let briefOpen: DemoBriefOpen

    init(briefOpen: DemoBriefOpen = .current) {
        self.briefOpen = briefOpen
        brief = BriefSheetSource(
            playback: briefOpen.makePlayback(),
            content: SampleBrief.heavierWeek,
            pulsesPlay: briefOpen.pulsesPlay
        )
    }

    /// S5: the brief card's body. Today: `present` as it is. A, B: the player is put where the option rests it
    /// (A: back at the start unless it is playing), then the sheet rises; the tap itself never starts the sound.
    func briefOpener(_ present: (() -> Void)?) -> (() -> Void)? {
        guard briefOpen.opensPaused, let present else { return present }
        let playback = brief.playback
        let option = briefOpen
        return {
            option.prepare(playback)
            present()
        }
    }

    /// S5 A, B: the brief card's own play button starts the brief in place (and pauses it again), without opening
    /// anything. Nil today: the play opens the sheet, as it did.
    var briefPlayer: (() -> Void)? {
        guard briefOpen.opensPaused else { return nil }
        let playback = brief.playback
        return { MiniPlayerContent.tapWell(on: playback) }
    }
}

extension View {
    /// The session's samples, where the pages and the app route table read them.
    func demoSamples(_ samples: DemoSamples) -> some View {
        environment(\.journalData, samples.journal)
            .environment(\.entriesData, samples.entries)
            .environment(\.settingsData, samples.settings)
            .environment(\.signOutFlow, samples.signOut)
            .environment(\.briefSheetSource, samples.brief)
            .environment(\.shareData, samples.share)
    }
}
#endif
