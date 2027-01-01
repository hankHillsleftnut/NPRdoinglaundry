//
//  LiveJournalData+Plan.swift
//  PW.everyone (contract 01 §8): the journal's side of "a reply needs a plan", kept out of `LiveJournalData.swift`
//  (file and type length). The old reply door is only ever asked about a message the person sent here just now,
//  so a refusal there raises the plans; the quiet line then stands where the reply would be. Once a plan is
//  confirmed, both reply doors are asked again.
//
import Foundation

extension LiveJournalData {
    func retroNeedsPlan(for clientEntryId: String) -> Bool {
        planNeeded.contains(clientEntryId)
    }

    /// The old reply door refused this entry's reply for want of a plan.
    func replyNeedsPlan(_ entry: String) {
        guard !stopped else { return }
        planNeeded.insert(entry)
        planGate?.raise(.reply)
    }

    /// A plan was confirmed: the replies the old door refused are asked for again.
    func askAgainAfterPlan() {
        guard !stopped, !planNeeded.isEmpty else { return }
        let entries = planNeeded
        planNeeded = []
        askAgain(about: entries)
    }
}

extension Flows.PlanGate {
    /// Joins the person's journal to the gate: its two reply doors say when a reply needed a plan, and are asked
    /// again when one is confirmed.
    func follow(_ journal: LiveJournalData) {
        journal.planGate = self
        journal.threads?.planGate = self
        whenUnlocked { [weak journal] in
            journal?.threads?.askAgainAfterPlan()
            journal?.askAgainAfterPlan()
        }
    }
}
