//
//  JournalThreadSource.swift
//  B.journal-messages (change 5 · F82 F85): what Retro says in the journal thread, after each of your messages.
//  Today it comes from the journal data: Retro's real reply when one came (F32), else its short acknowledgement,
//  only once the message is sent; "" is a silent reply. The threads backend (change 6) answers through this same
//  seam (24b: `Flows.ServerThreadSource` in LiveThreads.swift), adding only Retro's thinking dots (change 5b).
//
import Foundation

extension Flows {
    @MainActor
    protocol JournalThreadSource {
        /// Retro's words after this message, or nil when it hasn't answered (or never will); "" says nothing.
        func retroWords(for entry: Journal.Entry) -> String?
        /// Retro is still writing its reply to this message (change 5b's thinking dots, where the reply will appear).
        func retroThinking(for entry: Journal.Entry) -> Bool
        /// PW.everyone: Retro's reply to this message was refused for want of a plan (contract 01 §8): the quiet
        /// line that opens the plans stands where the reply would be.
        func needsPlan(for entry: Journal.Entry) -> Bool
    }

    /// Today's source: the journal data's reply or acknowledgement for a sent message.
    @MainActor
    struct EntriesThreadSource: JournalThreadSource {
        let data: any JournalData

        func retroWords(for entry: Journal.Entry) -> String? {
            guard entry.delivery == .sent, let id = entry.clientEntryId else { return nil }
            return data.retroLine(for: id)
        }

        func retroThinking(for entry: Journal.Entry) -> Bool {
            guard entry.delivery == .sent, let id = entry.clientEntryId else { return false }
            return data.retroThinking(for: id)
        }

        func needsPlan(for entry: Journal.Entry) -> Bool {
            guard entry.delivery == .sent, let id = entry.clientEntryId else { return false }
            return data.retroNeedsPlan(for: id)
        }
    }
}

extension Flows.JournalThreadSource {
    /// A source that can't tell never shows the thinking dots.
    func retroThinking(for _: Flows.Journal.Entry) -> Bool {
        false
    }

    /// A source that can't tell never asks for a plan.
    func needsPlan(for _: Flows.Journal.Entry) -> Bool {
        false
    }
}
