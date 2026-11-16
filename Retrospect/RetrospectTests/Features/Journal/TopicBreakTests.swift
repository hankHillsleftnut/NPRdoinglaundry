//
//  TopicBreakTests.swift
//  B.topic-break (change 36 · F137 F159): the stopgap rule (a gap over three hours) behind the seam the
//  server will feed, where the "new topic" line sits in the thread, and what steps back.
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
struct TopicBreakTests {
    private func entry(_ id: String, at minutes: Double) -> Flows.Journal.Entry {
        Flows.Journal.Entry(
            local: id, kind: .typed, text: "words \(id)",
            createdAt: Date(timeIntervalSince1970: 1_792_500_000 + minutes * 60), day: SampleJournalContent.today, delivery: .sent
        )
    }

    @Test("the stopgap marks a new topic after more than three hours of quiet, never before the first entry")
    func gapRule() {
        let entries = [entry("a", at: 0), entry("b", at: 60), entry("c", at: 60 + 181), entry("d", at: 60 + 181 + 180)]
        #expect(Flows.GapTopicBreaks().opensTopic(entries) == ["c"])
        #expect(Flows.GapTopicBreaks().opensTopic([]) == [])
        #expect(Flows.GapTopicBreaks().opensTopic([entry("a", at: 0)]) == [])
    }

    @Test("the line sits just before the entry that opens the topic, and only between two entries")
    func placement() {
        let entries = [entry("a", at: 0), entry("b", at: 400)]
        let items = JournalViewModel.items(entries: entries, acknowledgement: { _ in nil }, guess: nil, opensTopic: ["a", "b"])
        #expect(items.map(\.id) == ["a", "topic-b", "b"])
    }

    @Test("the guess stays on its own side of the line when the message you just sent opens the topic")
    func guessBeforeTheLine() {
        let entries = [entry("a", at: 0), entry("b", at: 400)]
        let guess = SampleJournalContent.guess(.offered)
        func ids(newest: String?, opensTopic: Set<String>) -> [String] {
            JournalViewModel.items(
                entries: entries, acknowledgement: { _ in "got it." }, guess: guess, newest: newest, opensTopic: opensTopic
            ).map(\.id)
        }
        // the line is drawn with the entry it opens, so the guess goes before the line, not between the two
        #expect(ids(newest: "b", opensTopic: ["b"]) == ["a", "guess-\(guess.id)", "topic-b", "b"])
        // no line: straight before the message you just sent, as before
        #expect(ids(newest: "b", opensTopic: []) == ["a", "guess-\(guess.id)", "b"])
        // not the one you just sent: after the last acknowledged entry, as before
        #expect(ids(newest: nil, opensTopic: ["b"]) == ["a", "topic-b", "b", "guess-\(guess.id)"])
    }

    @Test("everything before the last topic line steps back; a thread with no break keeps all of it")
    func earlierStepsBack() {
        let entries = [entry("a", at: 0), entry("b", at: 400), entry("c", at: 410)]
        let items = JournalViewModel.items(entries: entries, acknowledgement: { _ in nil }, guess: nil, opensTopic: ["b"])
        #expect(JournalViewModel.earlierTopic(items) == ["a"])
        let none = JournalViewModel.items(entries: entries, acknowledgement: { _ in nil }, guess: nil)
        #expect(JournalViewModel.earlierTopic(none).isEmpty)
    }

    /// A server source stands in behind the same seam: the page shows its breaks, not the stopgap's.
    private struct ServerSaid: Flows.TopicBreakSource {
        let ids: Set<String>
        func opensTopic(_: [Flows.Journal.Entry]) -> Set<String> {
            ids
        }
    }

    @Test("the seam takes another source (the server's detector later) with no page change")
    func seam() async {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        await model.load()
        model.topicBreaks = ServerSaid(ids: [])
        #expect(!model.thread.contains {
            if case .topicBreak = $0 {
                true
            } else {
                false
            }
        })
        let second = SampleJournalContent.todayEntries.sorted { $0.createdAt < $1.createdAt }[1].id
        model.topicBreaks = ServerSaid(ids: [second])
        #expect(model.thread.map(\.id).contains("topic-\(second)"))
    }
}
