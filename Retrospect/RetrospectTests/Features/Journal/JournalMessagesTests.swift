//
//  JournalMessagesTests.swift
//  B.journal-messages (change 5 · F82 F85 F120 F125 F137 F244): the journal is a thread of messages. Your words
//  are bubbles; Retro's words follow as plain text on the page; the guess still comes after Retro has answered.
//  Today the words come from the journal data (its acknowledgement or real reply) behind a seam the threads
//  backend (change 6) will feed.
//
import Foundation
import Testing
@testable import Retrospect

@MainActor
struct JournalMessagesTests {
    private func entry(_ id: String, _ delivery: Flows.Journal.Entry.Delivery = .sent) -> Flows.Journal.Entry {
        Flows.Journal.Entry(local: id, kind: .typed, text: "words \(id)", createdAt: Date(timeIntervalSince1970: 0), day: "2026-10-21", delivery: delivery)
    }

    @Test("Retro's words follow the message they answer; a message still on its way has none")
    func repliesFollow() {
        let items = JournalViewModel.items(
            entries: [entry("a"), entry("b", .waiting)], acknowledgement: { $0 == "a" ? "got it." : nil }, guess: nil, showsReplies: true
        )
        #expect(items.map(\.id) == ["a", "retro-a", "b"])
        guard case let .retro(after, text) = items[1] else {
            Issue.record("the reply is Retro's line")
            return
        }
        #expect(after == "a")
        #expect(text == "got it.")
    }

    @Test("a silent reply says nothing")
    func silent() {
        let items = JournalViewModel.items(entries: [entry("a")], acknowledgement: { _ in "" }, guess: nil, showsReplies: true)
        #expect(items.map(\.id) == ["a"])
    }

    @Test("the guess comes after Retro's answer, never between a message and its reply")
    func guessAfterReply() {
        let items = JournalViewModel.items(
            entries: [entry("a")], acknowledgement: { _ in "got it." }, guess: SampleJournalContent.guess(.offered), showsReplies: true
        )
        #expect(items.map(\.id).prefix(2) == ["a", "retro-a"])
        if case .guess = items.last {} else {
            Issue.record("the guess sits after the reply")
        }
    }

    /// The threads backend stands in behind the same seam.
    private struct Backend: Flows.JournalThreadSource {
        func retroWords(for _: Flows.Journal.Entry) -> String? {
            "from the threads backend"
        }
    }

    @Test("the page reads Retro's words through the seam the threads backend will feed")
    func seam() async {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        await model.load()
        model.threadSource = Backend()
        let replies = model.thread.compactMap { if case let .retro(_, text) = $0 { text } else { nil } }
        #expect(!replies.isEmpty)
        #expect(replies.allSatisfy { $0 == "from the threads backend" })
    }
}
