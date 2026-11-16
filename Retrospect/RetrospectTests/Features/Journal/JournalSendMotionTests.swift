//
//  JournalSendMotionTests.swift
//  B.chat-motion (change 5b · F129): A "lift and place" is the default; B "develop in place" only behind
//  the DEBUG switch; A starts the words at the box, never above their line.
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.serialized)
struct JournalSendMotionTests {
    @Test("A, lift and place, is the default; the DEBUG switch picks B, develop in place")
    func pick() {
        let defaults = UserDefaults.standard
        let kept = defaults.object(forKey: JournalSendMotion.debugKey)
        defer { defaults.set(kept, forKey: JournalSendMotion.debugKey) }
        defaults.removeObject(forKey: JournalSendMotion.debugKey)
        #expect(JournalSendMotion.current == .liftAndPlace)
        defaults.set(true, forKey: JournalSendMotion.debugKey)
        // the switch exists only in DEBUG builds; CI's Release run keeps A whatever is stored
        #if DEBUG
        #expect(JournalSendMotion.current == .developInPlace)
        #else
        #expect(JournalSendMotion.current == .liftAndPlace)
        #endif
        defaults.set(false, forKey: JournalSendMotion.debugKey)
        #expect(JournalSendMotion.current == .liftAndPlace)
    }

    @Test("A starts the words at the box: the composer's height below their line, never above it")
    func start() {
        #expect(JournalSendMotion.start(rise: 96) == 96)
        #expect(JournalSendMotion.start(rise: 0) == RDimension.space3)
        #expect(JournalSendMotion.start(rise: -40) == RDimension.space3)
    }

    @Test("the real sample's row selects send motion before send returns, after claiming, and after delivery")
    func sampleSendSelectsMotionAtInsertion() async throws {
        let clock = TestClock()
        let data = SampleJournalData(scenario: .full, clock: clock)
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        let loaded = try #require(data.today.value?.first)
        #expect(!model.sendArriving(loaded))
        let send = Task { await model.send("the words that lift from the box") }
        defer { send.cancel() }
        for _ in 0 ..< 1000 where clock.pendingSleeps == 0 {
            await Task.yield()
        }
        try #require(clock.pendingSleeps == 1, "the sample inserts the row before its delayed send returns")
        let row = try #require(data.today.value?.last)
        #expect(row.text == "the words that lift from the box")
        #expect(model.sendArriving(row), "the page must choose A or B on the insertion pass")
        model.noteDeliveries()
        #expect(model.sendArriving(row), "claiming the row must not replace its insertion transition")
        #expect(!model.sendArriving(loaded), "a loaded row keeps Set Down")
        clock.advance(by: SampleJournalData.sendDelay)
        await send.value
        #expect(model.sendArriving(row))
        #expect(model.arrival == row.id)
        #expect(model.landed == row.id)
    }

    @Test("a delayed outgoing row keeps its send identity, while a failed send marks no unrelated row")
    func delayedAndFailedSends() async throws {
        let data = ScriptedJournalData(entries: SampleJournalContent.todayEntries)
        data.holdsRows = true
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        let loaded = try #require(data.today.value?.first)
        await model.send("a held outgoing row")
        #expect(!model.sendArriving(loaded))
        data.deliverHeldRows()
        let row = try #require(data.today.value?.last)
        #expect(model.sendArriving(row))
        model.noteDeliveries()
        #expect(model.sendArriving(row))
        data.sendOutcome = .failed(Flows.Failure(.unknown))
        await model.send("not saved")
        let unrelated = Flows.Journal.Entry(
            local: "unrelated", kind: .typed, text: "not saved", createdAt: .distantPast,
            day: SampleJournalContent.today, delivery: .sent
        )
        #expect(!model.sendArriving(unrelated), "a failed send must leave no pending insertion match")
        #expect(!model.sendArriving(loaded))
        #expect(model.sendArriving(row), "a later failure does not erase an earlier outgoing row's identity")
    }

    @Test("a send begun before the first load claims no row that load brings: a failed one acknowledges nothing")
    func sendBeforeTheFirstLoad() async {
        let older = Flows.Journal.Entry(
            local: "older", kind: .typed, text: "the same words", createdAt: .distantPast,
            day: SampleJournalContent.today, delivery: .sent
        )
        let data = ScriptedJournalData(entries: [])
        data.show(.loading)
        data.sendOutcome = .failed(Flows.Failure(.unknown))
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        // the first load lands while the send is out, and the page notes the change
        data.whileSending = {
            data.show(.loaded([older]))
            #expect(!model.sendArriving(older), "an older row with the same words is not this send's")
            model.noteDeliveries()
        }
        await model.send("the same words")
        #expect(model.sendFailure != nil)
        #expect(model.arrival == nil, "the failed send must not rest the thread on an older entry")
        #expect(model.landed == nil, "the failed send must not acknowledge an older entry")
        #expect(!model.sendArriving(older))
    }

    @Test("a send after a failed first load (offline, an empty day) still arrives, takes its motion and lands")
    func sendAfterAFailedFirstLoad() async throws {
        let data = ScriptedJournalData(entries: [])
        data.show(.failed(Flows.Failure(.unknown)))
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.send("the first words of the day")
        let row = try #require(data.today.value?.last)
        #expect(model.sendArriving(row))
        #expect(model.arrival == row.id)
        data.set(.sent, for: row.id)
        model.noteDeliveries()
        #expect(model.landed == row.id)
    }

    @Test("a send after a failed load claims no sent row a later load brings back: a failed one acknowledges nothing")
    func failedSendAfterAFailedLoad() async {
        let older = Self.older(.sent)
        let data = ScriptedJournalData(entries: [])
        data.show(.failed(Flows.Failure(.unknown)))
        data.sendOutcome = .failed(Flows.Failure(.unknown))
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        // the retried load lands while the send is out, and the page notes the change
        data.whileSending = {
            data.show(.loaded([older]))
            #expect(!model.sendArriving(older), "an older sent row with the same words is not this send's")
            model.noteDeliveries()
            #expect(model.arrival == nil)
        }
        await model.send("the same words")
        #expect(model.sendFailure != nil)
        #expect(model.arrival == nil, "the failed send must not rest the thread on an older entry")
        #expect(model.landed == nil, "the failed send must not acknowledge an older entry")
        #expect(!model.sendArriving(older))
    }

    @Test("a send that saves nothing gives back a row it claimed on the way: it is not watched and never lands")
    func failedSendGivesItsRowBack() async {
        // an older row still on its way out is the one row a send after a failed load can mistake for its own
        let older = Self.older(.waiting)
        let data = ScriptedJournalData(entries: [])
        data.show(.failed(Flows.Failure(.unknown)))
        data.sendOutcome = .failed(Flows.Failure(.unknown))
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        data.whileSending = {
            data.show(.loaded([older]))
            model.noteDeliveries()
        }
        await model.send("the same words")
        #expect(model.arrival == nil)
        #expect(!model.sendArriving(older))
        data.set(.sent, for: older.id)
        model.noteDeliveries()
        #expect(model.landed == nil, "the row was never this send's, so its delivery is not acknowledged")
    }

    @Test("a send after a failed load that is saved claims its own row, not an older one with the same words")
    func savedSendAfterAFailedLoad() async throws {
        let older = Self.older(.sent)
        let data = ScriptedJournalData(entries: [])
        data.show(.failed(Flows.Failure(.unknown)))
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        data.whileSending = {
            data.show(.loaded([older]))
            model.noteDeliveries()
        }
        await model.send("the same words")
        let row = try #require(data.today.value?.last)
        #expect(row.id != older.id)
        #expect(model.sendFailure == nil)
        #expect(model.sendArriving(row))
        #expect(!model.sendArriving(older))
        #expect(model.arrival == row.id)
        #expect(model.landed == nil, "the row is waiting, not sent")
        data.set(.sent, for: row.id)
        model.noteDeliveries()
        #expect(model.landed == row.id)
    }

    private static func older(_ delivery: Flows.Journal.Entry.Delivery) -> Flows.Journal.Entry {
        Flows.Journal.Entry(
            local: "older", kind: .typed, text: "the same words", createdAt: .distantPast,
            day: SampleJournalContent.today, delivery: delivery
        )
    }
}
