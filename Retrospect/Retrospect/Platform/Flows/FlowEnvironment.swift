//
//  FlowEnvironment.swift
//  How screens reach the flows (ui-engineer.md §4): one environment value per flow protocol,
//  set once at the app's root (sample or live) and read by any screen. Screens never take a
//  concrete type and never import Platform/Backend.
//
import SwiftUI

extension EnvironmentValues {
    /// The journal's data: `SampleJournalData` or `LiveJournalData`. Nil only outside the app
    /// (a preview that forgot to set it), which a screen treats as loading.
    @Entry var journalData: (any Flows.JournalData)?
    /// The one player.
    @Entry var playback: (any Flows.Playback)?
    /// The person's podcast library (PC.live.tab); nil while signed out. The shell sets it for the route table's sheets.
    @Entry var podcastsData: (any Flows.PodcastsData)?
    /// PW.everyone: where "show the plans" is said; nil while signed out and on sample pages (nothing is paid there).
    @Entry var planGate: Flows.PlanGate?
    /// The first run's questions: `SampleFirstRunData` or `LiveFirstRunData` (FR.b1.data).
    @Entry var firstRun: (any Flows.FirstRun)?
    @Entry var briefShapes: (any Flows.BriefShapeStore)?
    /// The person's unfinished journal (J3); nil on the sample page and while signed out (nothing is kept).
    @Entry var journalDrafts: (any Flows.JournalDraftStore)?
}
