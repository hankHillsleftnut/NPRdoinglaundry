import Foundation
@testable import Retrospect
import Testing

struct BriefShapeTests {
    private let now = Date(timeIntervalSince1970: 1_792_569_600)

    @Test("shape precedence and the compact boundaries")
    func resolvesShapes() {
        let fresh = Flows.BriefShapeRecord.fresh(briefID: "a", at: now)
        let threeLooks = (0 ..< 3).reduce(fresh) { record, _ in record.applying(.look, at: now) }
        let cases: [(Flows.BriefShapeRecord?, Date, Flows.BriefShape)] = [
            (nil, now, .big),
            (fresh, now, .big),
            (fresh.applying(.look, at: now).applying(.look, at: now), now, .big),
            (threeLooks, now, .compact),
            (fresh, now.addingTimeInterval(8 * 60 * 60 - 1), .big),
            (fresh, now.addingTimeInterval(8 * 60 * 60), .compact),
            (threeLooks.applying(.started, at: now), now.addingTimeInterval(9 * 60 * 60), .mini),
            (fresh.applying(.ended, at: now), now, .done),
            (threeLooks.applying(.started, at: now).applying(.ended, at: now), now, .done),
            (fresh.applying(.progressed(seconds: 90, duration: 100), at: now), now, .done),
            (.fresh(briefID: "b", at: now), now, .big),
        ]
        for (record, time, expected) in cases {
            #expect(Flows.BriefShape.resolve(record, now: time) == expected)
        }
    }

    @Test("progress never un-hears; completion starts at ninety percent and start keeps its first time")
    func reducesEvents() {
        let fresh = Flows.BriefShapeRecord.fresh(briefID: "a", at: now)
        let looked = fresh.applying(.look, at: now)
        #expect(looked.looks == 1)
        #expect(looked.firstSeenAt == now)
        let started = looked.applying(.started, at: now).applying(.started, at: now.addingTimeInterval(10))
        #expect(started.startedAt == now)
        let heard = started.applying(.progressed(seconds: 89, duration: 100), at: now)
        #expect(heard.doneAt == nil)
        let soughtBack = heard.applying(.progressed(seconds: 10, duration: nil), at: now)
        #expect(soughtBack.positionSeconds == 89)
        #expect(soughtBack.durationSeconds == 100)
        let done = soughtBack.applying(.progressed(seconds: 90, duration: 100), at: now.addingTimeInterval(20))
        #expect(done.doneAt == now.addingTimeInterval(20))
        #expect(done.applying(.progressed(seconds: 1, duration: 100), at: now).doneAt == done.doneAt)
        #expect(fresh.applying(.ended, at: now).doneAt == now)
    }
}
