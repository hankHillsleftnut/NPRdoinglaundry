@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// Change 40 (F149) and the app side of change 51 (F161): the tiles' row for 8 and for 13, the return key,
/// the longer rest under VoiceOver, and the bar for typing lag: a keystroke redraws the tiles' own small
/// view and never the page's ticket.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct InviteCodeEntryTests {
    static let short = "7KQ2M9XD"

    private func model(_ source: ScriptedInviteSource, clock: TestClock) -> InviteModel {
        let made = InviteModel(
            phase: .typed, source: source, signIn: source, firstName: "sam",
            sleep: { duration in try? await clock.sleep(for: duration) }
        )
        made.shortCodesMinted = true // these tests are the 8-character path, as it will be once codes are minted
        return made
    }

    private func type(_ text: String, into model: InviteModel, after field: String = "") {
        var held = field
        for character in text {
            held.append(character)
            model.setCode(held)
        }
    }

    /// Time passes once the model is waiting on it (a wait that has not begun would miss the clock's move).
    private func pass(_ duration: Duration, on clock: TestClock) async {
        while clock.pendingSleeps == 0, !Task.isCancelled {
            await Task.yield()
        }
        clock.advance(by: duration)
    }

    private func drain() async {
        for _ in 0 ..< 200 {
            await Task.yield()
        }
    }

    // MARK: The row

    /// 17 Pro (354 ticket), SE (335) and a 440-wide phone (392), inside the stub's 20 of padding.
    static let rows: [CGFloat] = [314, 295, 352]

    @Test("8 tiles sit 4 · 4, edge to edge, and the other five wait out of sight past the right edge", arguments: rows)
    func shortRow(width: CGFloat) {
        let row = RTicketTileRow(width: width, slots: 8)
        #expect(row.frame(0).x == 0)
        #expect(abs(row.frame(7).x + row.frame(7).width - width) < 0.01)
        for index in 0 ..< 8 {
            #expect(row.frame(index).width == RTicketTileRow.wide)
        }
        // inside a group the tiles are 3 apart; the two groups are further apart than that
        #expect(abs(row.frame(1).x - row.frame(0).x - row.frame(0).width - RTicketTileRow.gap) < 0.01)
        #expect(row.frame(4).x - (row.frame(3).x + row.frame(3).width) >= RDimension.space2)
        for index in 8 ..< 13 {
            #expect(row.frame(index).x >= width + RTicketTileRow.overhang, "tile \(index) would show")
            #expect(!row.isShown(index))
        }
    }

    @Test("13 tiles sit 4 · 4 · 4 · 1 at today's size: edge to edge, or 8 past each edge on the narrowest phone", arguments: rows)
    func longRow(width: CGFloat) {
        let row = RTicketTileRow(width: width, slots: 13)
        let over = row.frame(12).x + row.frame(12).width - width
        #expect(abs(row.frame(0).x + over) < 0.01, "centred")
        #expect(over >= -0.01 && over <= RDimension.space2 + 0.01, "inside the stub's padding: \(over)")
        #expect(width < 300 || abs(over) < 0.01, "edge to edge wherever it fits")
        for index in 0 ..< 13 {
            #expect(row.frame(index).width == RTicketTileRow.narrow)
            #expect(row.isShown(index))
        }
        let between = row.frame(4).x - (row.frame(3).x + row.frame(3).width)
        #expect(between >= RDimension.space2 - 0.01)
        #expect(abs(row.frame(8).x - (row.frame(7).x + row.frame(7).width) - between) < 0.01)
        #expect(abs(row.frame(12).x - (row.frame(11).x + row.frame(11).width) - between) < 0.01)
    }

    @Test("as the row re-flows from 8 to 13 no two tiles ever touch, at any moment, with a little overshoot too", arguments: rows)
    func reflowNeverCrosses(width: CGFloat) {
        let from = RTicketTileRow(width: width, slots: 8)
        let to = RTicketTileRow(width: width, slots: 13)
        for step in -2 ... 42 {
            let t = CGFloat(step) / 40
            var lastEdge = -CGFloat.infinity
            for index in 0 ..< 13 {
                let a = from.frame(index)
                let b = to.frame(index)
                let x = a.x + (b.x - a.x) * t
                let tileWidth = a.width + (b.width - a.width) * t
                #expect(x >= lastEdge + 1, "tiles \(index - 1) and \(index) meet at \(t)")
                lastEdge = x + tileWidth
            }
        }
    }

    // MARK: The model's row and its rests

    @Test("the row is 8 until a ninth character, and holds at 13 while a wrong older code clears")
    func slotsWhileClearing() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let box = ModelBox()
        let seen = SlotsSeen()
        let model = InviteModel(
            phase: .typed, source: source, signIn: source, firstName: "sam",
            sleep: { _ in
                await MainActor.run {
                    if let model = box.model, !model.tiles.isEmpty {
                        seen.whileClearing.insert(model.tileSlots)
                    }
                }
            }
        )
        box.model = model
        #expect(model.tileSlots == 8)
        type(Self.short, into: model)
        #expect(model.tileSlots == 8)
        seen.whileClearing = []
        type("4", into: model, after: Self.short)
        #expect(model.tileSlots == 13)
        type("RTAB", into: model, after: Self.short + "4")
        await observedUntil { model.wrongCodes == 1 && model.tiles.isEmpty }
        #expect(seen.whileClearing == [13], "the row never re-flowed half way through the clearing")
        await observedUntil { model.tileSlots == 8 }
    }

    @Test("the rest before 8 characters are checked is 0.6 s: not at 0.59, yes at 0.6")
    func settleLength() async {
        let source = ScriptedInviteSource()
        let clock = TestClock()
        let model = model(source, clock: clock)
        #expect(InviteModel.settle == .milliseconds(600))
        type(Self.short, into: model)
        await pass(.milliseconds(590), on: clock)
        await drain()
        #expect(source.typedCodes.isEmpty)
        clock.advance(by: .milliseconds(10))
        await observedUntil { model.phase == .ready }
        #expect(source.typedCodes == [Self.short])
    }

    @Test("each key starts the rest again: 8 characters typed slowly still wait for the full rest after the last")
    func restStartsAgain() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        await pass(.milliseconds(500), on: clock)
        model.setCode(String(Self.short.dropLast()))
        model.setCode(Self.short)
        await drain()
        await pass(.milliseconds(500), on: clock)
        await drain()
        #expect(source.typedCodes.isEmpty, "1 s since the first 8th key, but only 0.5 s since the last")
        clock.advance(by: .milliseconds(100))
        await observedUntil { model.notice == .wrongCode }
        #expect(source.typedCodes == [Self.short])
    }

    @Test("with VoiceOver or Switch Control the rest is 4 s, so a slow ninth key still gets there first")
    func slowKeysRestLonger() async {
        let source = ScriptedInviteSource()
        let clock = TestClock()
        let model = model(source, clock: clock)
        model.slowKeys = true
        type(Self.short, into: model)
        await pass(.milliseconds(3900), on: clock)
        await drain()
        #expect(source.typedCodes.isEmpty)
        clock.advance(by: .milliseconds(100))
        await observedUntil { model.phase == .ready }
    }

    @Test("a quiet 'no' is said aloud once, with the words on the page, and never counts as a shake")
    func quietRefusalIsSpoken() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        await pass(.seconds(1), on: clock)
        await observedUntil { model.quietRefusals == 1 }
        #expect(model.wrongCodes == 0)
        #expect(model.warnings == 0)
        #expect(model.spokenFailure == model.stubInstruction()?.words, "the words the stub shows")
        #expect(model.spokenFailure == "that code didn't work. check it, or ask for another.")
    }

    @Test("return checks 8 characters at once and means it: a wrong code shakes and clears")
    func returnInsists() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        let done = Task { await model.submitTyped(insisted: true) }
        while !model.tiles.isEmpty, !Task.isCancelled {
            clock.advance(by: .milliseconds(30))
            await Task.yield()
        }
        await done.value
        #expect(source.typedCodes == [Self.short], "the rest that was running sends nothing more")
        #expect(model.wrongCodes == 1)
        clock.advance(by: .seconds(5))
        await drain()
        #expect(source.typedCodes == [Self.short])
    }

    @Test("return with anything but 8 or 13 characters checks nothing")
    func returnOnAPartialCode() async {
        let source = ScriptedInviteSource()
        let model = model(source, clock: TestClock())
        type("7KQ2M", into: model)
        await model.submitTyped(insisted: true)
        #expect(source.typedCodes.isEmpty)
        #expect(model.phase == .typed)
    }

    @Test("the sample accepts its 13-character code and its 8-character one, and nothing else")
    func sampleCodes() async {
        let sample = SampleInviteSource()
        #expect(await sample.type(code: SampleInvite.code) == .printing(SampleInvite.face))
        #expect(await sample.type(code: SampleInvite.shortCode) == .printing(SampleInvite.face))
        #expect(await sample.type(code: String(SampleInvite.code.prefix(8))) == .refused(nil, .invalid))
        #expect(!SampleInvite.code.hasPrefix(SampleInvite.shortCode))
    }

    // MARK: Typing lag (change 40)

    @Test("a keystroke redraws the tiles' own view and never the page's ticket")
    func aKeyRedrawsOnlyTheTiles() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let model = InviteModel.sample(.typed)
        window.rootViewController = UIHostingController(rootView: InviteScreen(model: model, sampleTaps: true))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        // the page is laid out and at rest: its ticket has stopped being rebuilt
        var page = -1
        for _ in 0 ..< 50 where page != InviteTypingProbe.page || InviteTypingProbe.tiles == 0 {
            page = InviteTypingProbe.page
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(InviteTypingProbe.page > 0, "the page never drew its ticket")
        let pageBefore = InviteTypingProbe.page
        let tilesBefore = InviteTypingProbe.tiles
        var field = ""
        for character in "7KQ2M9X" {
            field.append(character)
            model.setCode(field)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(model.tiles == "7KQ2M9X")
        #expect(InviteTypingProbe.tiles >= tilesBefore + 7, "each key reached the tiles")
        #expect(InviteTypingProbe.page == pageBefore, "a key rebuilt the page's ticket \(InviteTypingProbe.page - pageBefore) time(s)")
    }

    @Test("the page's ticket takes no code while typing: the stub leaves the row to the live tiles")
    func ticketCarriesNoTypedCode() {
        let model = InviteModel.sample(.typedFilled)
        let stage = InviteScreen(model: model).ticketView(TicketGeometry(width: 354, compact: false), fallen: false)
        #expect(stage.tiles.isEmpty)
        #expect(stage.liveTiles)
        let ready = InviteModel.sample(.readyShort)
        let printed = InviteScreen(model: ready).ticketView(TicketGeometry(width: 354, compact: false), fallen: false)
        #expect(printed.tiles == SampleInvite.shortCode)
        #expect(!printed.liveTiles)
    }
}

@MainActor
final class SlotsSeen {
    var whileClearing: Set<Int> = []
}
