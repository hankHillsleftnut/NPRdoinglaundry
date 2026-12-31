//
//  NoteSending.swift
//  The "what's going on?" seam (contract 00 §5c): one line to the people who make retro. The sheet builds
//  against `Flows.NoteSending` with sample data; Platform's `LiveNoteSender` posts it to `POST /v2/feedback`.
//  A note is the person's words, written to us on purpose, with the page they came from and nothing else:
//  what the app did goes in "send a report", never here.
//
import Foundation
import SwiftUI

extension Flows {
    /// One note, as it is sent.
    struct Note: Equatable, Sendable {
        /// What a note may be about; the person picks one or none.
        enum About: String, CaseIterable, Codable, Sendable {
            case problem, idea, love
        }

        /// The door's limit on the words, counted as the door counts: UTF-16 units (a JavaScript string's length).
        static let mostWords = 1000

        /// Made on the phone. Sending the same note again with the same id stores it once.
        let id: UUID
        var words: String
        var about: About?
        /// The page the person came from, by its closed-list id.
        var screen: Platform.Diagnostics.Screen?

        /// The words as the door will keep them: trimmed.
        static func trimmed(_ words: String) -> String {
            words.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// How long the trimmed words are, in the door's count.
        static func length(of words: String) -> Int {
            trimmed(words).utf16.count
        }
    }

    enum NoteOutcome: Equatable, Sendable {
        /// The server has it.
        case sent
        /// The phone has no connection: nothing was sent.
        case offline
        /// It did not go. The same note may be sent again, with the same id.
        case failed
        /// The server already holds this id with other words: the next try needs a new id.
        case taken
    }

    @MainActor
    protocol NoteSending: AnyObject {
        /// The page the note will name: where the person was before they came to write.
        func origin() async -> Platform.Diagnostics.Screen?
        /// The sheet opened.
        func opened() async
        var isOnline: Bool { get async }
        /// Sends the note once. Never throws to a view, never retries by itself.
        func send(_ note: Note) async -> NoteOutcome
    }
}

extension EnvironmentValues {
    /// The note sender: `SampleNoteSender` in the lab and previews. Nil in the app, where the presenter makes the live one.
    @Entry var noteSender: (any Flows.NoteSending)?
    /// Opens "what's going on?" from anywhere under `.saySomething()`; nil where there is nobody to send as (no dead control).
    @Entry var openSaySomething: (() -> Void)?
}
