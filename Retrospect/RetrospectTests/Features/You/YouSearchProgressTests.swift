import Foundation
@testable import Retrospect
import Testing

/// Change 17 (F110): pressing search says what is happening at once, shows the sources as they are
/// found, then lands the answer and numbers the rows it used. Words are honest: no made-up counts.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct YouSearchProgressTests {
    /// A clock the test moves: each pause waits until the test lets the next stage through.
    private final class Stages: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [CheckedContinuation<Void, any Error>] = []
        private(set) var asked: [Duration] = []
        private var cancelled = 0

        func pause(_ duration: Duration) async throws {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    asked.append(duration)
                    waiting.append(continuation)
                }
            }
            if Task.isCancelled {
                lock.withLock { cancelled += 1 }
                throw CancellationError()
            }
        }

        var count: Int {
            lock.withLock { waiting.count }
        }

        var cancellations: Int {
            lock.withLock { cancelled }
        }

        /// Lets the oldest pause end.
        func tick() {
            lock.withLock { waiting.isEmpty ? nil : waiting.removeFirst() }?.resume()
        }

        func stop() {
            let all = lock.withLock { let all = waiting; waiting = []; return all }
            all.forEach { $0.resume(throwing: CancellationError()) }
        }
    }

    private func settle() async {
        for _ in 0 ..< 20 {
            await Task.yield()
        }
    }

    @Test("the reported wait: within the same turn as pressing search the page says what is happening, then shows found rows, then numbers the used ones")
    func saysWhatIsHappening() async {
        let data = SteppedYou()
        data.hasFastList = true
        let stages = Stages()
        let model = YouModel(data: data, pause: { try await stages.pause($0) })
        #expect(model.search == nil)
        #expect(!model.showsResults)
        model.query = SampleYou.moveQuestion
        let asking = Task { await model.ask() }
        await data.waitForPending(1)
        // at once: words, no number, no rows, and the place for the answer
        #expect(model.search?.line == "looking through your notes…")
        #expect(model.showsResults)
        #expect(model.shownAnswer == nil)
        #expect(model.rows.isEmpty)
        // the fast list answers: a real number, and its rows, none numbered
        await data.waitForFinding(1)
        #expect(data.foundQuestions == [SampleYou.moveQuestion])
        data.find(at: 0, SampleYou.moveFound)
        await settle()
        #expect(model.search?.line == "found 11 · reading…")
        #expect(model.rows == SampleYou.moveFound)
        #expect(model.rows.allSatisfy { $0.number == nil })
        // the stages move on the clock; the number stays the real one
        await waitFor(stages, 1)
        stages.tick()
        await settle()
        #expect(model.search?.line == "found 11 · reading…")
        stages.tick()
        await settle()
        #expect(model.search?.line == "found 11 · writing…")
        stages.tick()
        await settle()
        #expect(model.search?.line == "found 11 · still writing…")
        #expect(stages.asked == [.seconds(2), .milliseconds(2500), .seconds(10)])
        // the answer lands: the line goes, the rows it used are numbered 1... in the order it cites them
        data.reply(at: 0, SampleYou.moveAnswer)
        await asking.value
        #expect(model.search == nil)
        #expect(model.shownAnswer == SampleYou.moveAnswer)
        #expect(model.rows.map(\.number) == [1, 2, 3, 4, 5] + Array(repeating: nil, count: 7))
        // the same rows, not new ones: every found row the answer kept has the id it had
        let found = Set(SampleYou.moveFound.map(\.id))
        #expect(model.rows.count { found.contains($0.id) } == 10)
        stages.stop()
    }

    private func waitFor(_ stages: Stages, _ count: Int) async {
        while stages.count < count {
            await Task.yield()
        }
    }

    @Test("no fast list, or one that fails: staged words only, never a number")
    func stagedWordsOnly() async {
        let data = SteppedYou()
        let stages = Stages()
        let model = YouModel(data: data, pause: { try await stages.pause($0) })
        model.query = "anything"
        let asking = Task { await model.ask() }
        await data.waitForPending(1)
        var lines = [model.search?.line]
        for _ in 0 ..< 3 {
            await waitFor(stages, 1)
            stages.tick()
            await settle()
            lines.append(model.search?.line)
        }
        #expect(lines == ["looking through your notes…", "reading…", "writing…", "still writing…"])
        #expect(lines.allSatisfy { $0?.contains(where: \.isNumber) == false })
        #expect(model.rows.isEmpty)
        data.reply(at: 0, SampleYou.nothingFound)
        await asking.value
        #expect(model.search == nil)
        stages.stop()
    }

    @Test("the line's words: real counts only; fifteen is the most the list returns; nothing close is said plainly")
    func lines() {
        typealias Search = YouModel.Search
        #expect(Search.line(.looking, found: nil) == "looking through your notes…")
        #expect(Search.line(.looking, found: 12) == "looking through your notes…")
        #expect(Search.line(.reading, found: 12) == "found 12 · reading…")
        #expect(Search.line(.reading, found: 1) == "found 1 · reading…")
        #expect(Search.line(.writing, found: 15) == "found the 15 closest · writing…")
        #expect(Search.line(.reading, found: 0) == "still looking…")
        #expect(Search.line(.stillWriting, found: 0) == "still looking…")
        #expect(SearchStatusLine.spoken("found 12 · reading…") == "found 12, reading")
    }

    @Test("a late fast list never touches a newer question, a landed answer or a cleared page")
    func lateFastList() async {
        let data = SteppedYou()
        data.hasFastList = true
        var instant = ContinuousClock.now
        let stages = Stages()
        let model = YouModel(data: data, now: { instant }, pause: { try await stages.pause($0) })
        model.query = "first"
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        await data.waitForFinding(1)
        instant += .seconds(1)
        model.query = "second"
        let second = Task { await model.ask() }
        await data.waitForPending(2)
        await data.waitForFinding(2)
        // the first question's list arrives after the second was asked
        data.find(at: 0, SampleYou.moveFound)
        await settle()
        #expect(model.search?.found == nil)
        #expect(model.search?.line == "looking through your notes…")
        data.reply(at: 0, SampleYou.nothingFound)
        await first.value
        #expect(model.search?.line == "looking through your notes…", "the old cancelled submission cannot clear the current search")
        data.reply(at: 1, SampleYou.sleepAnswer)
        await second.value
        // the second question's list arrives after its answer landed
        data.find(at: 1, SampleYou.moveFound)
        await settle()
        #expect(model.search == nil)
        #expect(model.rows == SampleYou.sleepAnswer.sources)
        model.clear()
        #expect(model.search == nil)
        #expect(!model.showsResults)
        stages.stop()
    }

    @Test("asking again shows the new search, not the answer to the question before; a failure ends the wait")
    func reaskAndFailure() async {
        let data = SteppedYou()
        var instant = ContinuousClock.now
        let stages = Stages()
        let model = YouModel(data: data, now: { instant }, pause: { try await stages.pause($0) })
        model.query = "first"
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        data.reply(at: 0, SampleYou.sleepAnswer)
        await first.value
        #expect(model.shownAnswer == SampleYou.sleepAnswer)
        instant += .seconds(1)
        model.query = "second"
        let second = Task { await model.ask() }
        await data.waitForPending(2)
        #expect(model.shownAnswer == nil)
        #expect(model.rows.isEmpty)
        #expect(model.search != nil)
        data.fail(at: 1, .offline)
        await second.value
        #expect(model.search == nil)
        #expect(model.phase == .failed(.offline, previous: SampleYou.sleepAnswer))
        stages.stop()
    }

    @Test("cancelling or stopping a held search ends its progress and side tasks without a replacement question", arguments: [false, true])
    func terminatedSearch(stopped: Bool) async {
        let data = SteppedYou()
        data.hasFastList = true
        let stages = Stages()
        let model = YouModel(data: data, pause: { try await stages.pause($0) })
        model.query = "held question"
        let asking = Task { await model.ask() }
        await data.waitForPending(1)
        await data.waitForFinding(1)
        await waitFor(stages, 1)
        if stopped {
            data.isStopped = true
        } else {
            asking.cancel()
        }
        data.reply(at: 0, SampleYou.sleepAnswer)
        await asking.value
        #expect(model.search == nil)
        #expect(model.phase == .rest)
        #expect(!model.showsResults)
        // Release both held side tasks: cancellation must already have reached each one.
        data.find(at: 0, SampleYou.moveFound)
        stages.tick()
        await settle()
        #expect(data.foundCancelled == 1)
        #expect(stages.cancellations == 1)
        #expect(stages.count == 0)
        #expect(stages.asked.count == 1)
        #expect(model.search == nil)
        #expect(data.questions == ["held question"])
        stages.stop()
    }
}

/// Numbers by first use (Y.live-steps): the brain numbers by rank; the page numbers as you read.
struct YouSearchNumberingTests {
    private func source(_ n: Int, via: Backend.You.Via = .document) -> Backend.You.Search.Source {
        var source = Backend.You.Search.Source(
            n: n,
            source: .init(kind: .entry, id: "id-\(n)", label: nil),
            via: via,
            date: "2025-03-14",
            snippet: "line \(n)",
            matches: []
        )
        source.title = "Title \(n)"
        source.kindLabel = "doc"
        return source
    }

    @Test func numberedInTheOrderTheAnswerCitesThem() {
        let wire = Backend.You.Search(
            id: "fixture", query: "q", outcome: .found,
            sentences: [
                .init(text: "First.", cites: [8], sure: .unknown),
                .init(text: "Second.", cites: [1, 4, 8], sure: .unknown),
                .init(text: "Third.", cites: [], sure: .unknown),
                .init(text: "Fourth.", cites: [12, 99], sure: .unknown),
            ],
            guessCount: 0, abstain: nil, sources: (1 ... 12).map { source($0) }
        )
        let answer = Flows.YouWords.search(wire)
        #expect(answer.headline.map(\.sources) == [[1], [2, 3, 1], [], [4]])
        #expect(AnswerText.plain(answer.headline) == "First.\u{00A0}1 Second.\u{00A0}2,\u{00A0}3,\u{00A0}1 Third. Fourth.\u{00A0}4")
        #expect(answer.sources.prefix(4).map(\.id) == ["entry:id-8", "entry:id-1", "entry:id-4", "entry:id-12"])
        #expect(answer.sources.map(\.number) == [1, 2, 3, 4] + Array(repeating: nil, count: 8))
        // the ones it only read keep the search's order
        #expect(answer.sources.dropFirst(4).map(\.id) == [2, 3, 5, 6, 7, 9, 10, 11].map { "entry:id-\($0)" })
    }

    @Test func theFastListMapsToTheSameRowsWithoutNumbers() {
        let found = Backend.You.Found(id: "fixture", count: 2, sources: [
            .init(source: .init(kind: .entry, id: "id-8", label: nil), via: .document, date: "2025-03-14", title: "Title 8", kindLabel: "doc"),
            .init(source: .init(kind: .entry, id: "id-2", label: nil), via: .journal, date: nil, title: "three weeks in", kindLabel: "your note"),
        ])
        let rows = Flows.YouWords.found(found)
        #expect(rows == [
            .init(id: "entry:id-8", number: nil, title: "Title 8", meta: "doc · mar 2025", symbol: "doc.text", open: .source(kind: "entry", id: "id-8")),
            .init(id: "entry:id-2", number: nil, title: "\"three weeks in\"", meta: "your note", symbol: "pencil", open: .entry(id: "id-2")),
        ])
    }
}
