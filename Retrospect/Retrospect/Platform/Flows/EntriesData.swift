//
//  EntriesData.swift
//  JR.live.drawer: the seam the journal's other pages read, JR-3 all entries (the drawer) and JR-4
//  one entry. Live code: `LiveEntriesData` (`LiveJournalData+Drawer`) answers it from the person's
//  real entries, one per person over their `LiveJournalData`; the sample (`SampleEntriesData`, in
//  `Features/Entries/Sample`) answers it for the launcher and the lab. The pages read only this
//  protocol, so they never change when the backend attaches. The pages themselves stay dark until
//  JR.mount.drawer (ReleaseRouteTableTests fences `Features/Entries`).
//
import Foundation
import Observation

/// What the drawer and the entry page need from the journal.
/// Observable, so the drawer redraws when the phone goes offline or comes back.
@MainActor
protocol EntriesData: AnyObject, Observable {
    /// A page of entries, newest first; with a `query`, only the ones that match, with their spans
    /// (contract 02 §5, the same call as `Flows.JournalData.entries`).
    func entries(cursor: String?, query: String?) async -> Result<Flows.Page<Flows.Journal.Entry>, Flows.Failure>
    /// One entry, kept on the phone or from the server (JR-4; the same call as `Flows.JournalData.entry`).
    func entry(id: String) async -> Result<Flows.Journal.Entry, Flows.Failure>
    /// Sends again an entry that didn't send (the row's "tap to retry").
    func retry(clientEntryId: String) async
    /// The phone has no connection: the drawer says so in one grey line and lists what it keeps.
    var isOffline: Bool { get }
    /// The person's local day, `YYYY-MM-DD`, and the time zone their times are read in.
    var today: String { get }
    var timeZone: TimeZone { get }
}
