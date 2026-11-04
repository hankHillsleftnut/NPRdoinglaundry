import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TimedReadAloudTests {
    private func settle(_ condition: () -> Bool) async throws {
        let limit = ContinuousClock.now.advanced(by: .seconds(1))
        while !condition(), ContinuousClock.now < limit {
            await Task.yield()
        }
        try #require(condition())
    }

    @Test("the silent reading is pending at 7.999 s and finishes at 8 s")
    func takesEightSeconds() async throws {
        let clock = TestClock()
        let reading = TimedReadAloud(clock: clock)
        var result: Bool?
        let run = Task { result = await reading.read() }
        defer { run.cancel() }
        try await settle { clock.pendingSleeps == 1 }
        clock.advance(by: .milliseconds(7999))
        #expect(clock.pendingSleeps == 1)
        #expect(result == nil)
        clock.advance(by: .milliseconds(1))
        await run.value
        #expect(result == true)
    }

    @Test("stop returns false; leaving a page stops its timer and a late end moves nothing")
    func stoppedReadingAndOffScreenModel() async throws {
        let clock = TestClock()
        let reading = TimedReadAloud(clock: clock)
        let read = Task { await reading.read() }
        defer { read.cancel() }
        try await settle { clock.pendingSleeps == 1 }
        reading.stop()
        clock.advance(by: .seconds(8))
        #expect(await read.value == false)

        var advances = 0
        let model = PrivacyModel(readAloud: TimedReadAloud(clock: clock), onAdvance: { advances += 1 }, onBack: {})
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await settle { clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(3))
        model.pageLeft()
        clock.advance(by: .seconds(5))
        await run.value
        #expect(advances == 0)
        #expect(model.phase == .offScreen)
    }

    @Test("cancelling the reading returns false")
    func cancelledReading() async throws {
        let clock = TestClock()
        let reading = TimedReadAloud(clock: clock)
        let run = Task { await reading.read() }
        defer { run.cancel() }
        try await settle { clock.pendingSleeps == 1 }
        run.cancel()
        #expect(await run.value == false)
        #expect(clock.pendingSleeps == 0)
    }
}
