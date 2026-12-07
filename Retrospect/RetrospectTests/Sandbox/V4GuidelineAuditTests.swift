#if DEBUG
import Foundation
@testable import Retrospect
import Testing

/// 7 Dec (N7: "make sure each one of these peuices of code follows the guideines I set uout"): the guideline audit's
/// fixes to the demo, so they stay fixed. Each test names its 09 row.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct V4GuidelineAuditTests {
    private static func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Sandbox/VoiceDemo")
        return try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    /// B6: a second send waits its turn, and stop writes out whatever Retro still owes, whole.
    @Test func aSecondSendNeverCutsTheFirstAnswerOff() {
        let run = V4Run(session: V4.earlier[0])
        run.send("first line")
        run.send("second line")
        run.stop()
        let answers = run.written.filter(\.isRetro)
        #expect(answers.count == 2)
        #expect(answers[0].paragraphs == [V4Run.writtenReply(0, live: false)])
        #expect(answers[1].paragraphs == [V4Run.writtenReply(1, live: false)])
    }

    /// C1: lines typed into an earlier session come back when it opens again ("added to this journal" is kept).
    @Test func linesTypedIntoAnEarlierSessionAreThereNextTime() {
        let first = V4Run(session: V4.earlier[0])
        first.send("kept line")
        first.stop()
        let again = V4Run(session: V4.earlier[0], kept: first.written)
        #expect(again.turns.contains { !$0.isRetro && $0.paragraphs == ["kept line"] })
        let home = (try? Self.source("V4Home.swift")) ?? ""
        #expect(home.contains("added[id] = run.written"))
    }

    /// B3, D1, B6, E3, E1 on the throw: caught mid-flight from where it's drawn, put down when the system takes the
    /// touch, a close during a drag ends the drag, Reduce Motion fades in place, and VoiceOver can scrub it closed.
    @Test func theThrowIsCaughtResetAndFadedUnderReduceMotion() throws {
        let host = try Self.source("V4Throw.swift")
        #expect(host.contains("dx = base.x + t.width"))
        #expect(host.contains("if catching { catchHere() }"))
        #expect(host.contains("dx = probe.dx"))
        #expect(host.contains(".onChange(of: touching)"))
        #expect(host.contains(".onChange(of: scenePhase)"))
        #expect(host.contains("if owns == true { owns = false }"))
        #expect(host.contains("withAnimation(RMotion.standard(RNumber.motionDurationFast)) { appear = 1 }"))
        #expect(host.contains(".accessibilityAction(.escape)"))
        // no raw curve, spring or one-off shadow left at a call site
        #expect(!host.contains(".easeOut("))
        #expect(!host.contains(".easeInOut("))
        #expect(!host.contains(".interpolatingSpring("))
        #expect(!host.contains(".shadow(color: .black"))
    }

    /// A1 (flow-coverage): the ready card, turned over, is a note, not a control.
    @Test func theTurnedOverReadyCardIsNotAButton() throws {
        let home = try Self.source("V4Home.swift")
        #expect(home.contains(".disabled(done)"))
        #expect(home.contains(".accessibilityRemoveTraits(done ? .isButton : [])"))
    }

    /// E1: the quiet stop is announced and can be put off with an action, not only a touch.
    @Test func theQuietStopSpeaksAndHasAKeepGoingAction() throws {
        let page = try Self.source("V4SessionPage.swift")
        #expect(page.contains("AccessibilityNotification.Announcement"))
        #expect(page.contains(".accessibilityAction(named: \"keep going\")"))
        let bar = try Self.source("V4Bar.swift")
        #expect(bar.contains(".accessibilityAction(named: \"keep going\") { run.keepGoing() }"))
    }

    /// F311: the demo's buttons take rPress's tap-only style; a `.plain` style right before it would win and let a
    /// drag's lift open a card.
    @Test func everyPressedButtonIsTapOnly() throws {
        for name in ["V4Home.swift", "V4Bar.swift", "V4SessionPage.swift"] {
            let lines = try Self.source(name).components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            for (index, line) in lines.enumerated() where line.hasPrefix(".rPress(") && index > 0 {
                #expect(lines[index - 1] != ".buttonStyle(.plain)", "\(name):\(index + 1)")
            }
        }
    }

    /// N8 ("a weird treatment for the cards"): tiles sit at the card level, not the grab level.
    @Test func tilesSitOnTheCardLevel() throws {
        // N9 (7 Dec, "They need to be skeuomorphic"): the physical card is the default; card stays as a switch
        #expect(V4TileLook.current == .skeu)
        #expect(V4TileLook.skeuStack == RElevation.boxShadowComposerRest + [V4TileLook.skeuStack.last!])
        #expect(V4TileLook.skeuStack.last?.inset == true)
        #expect(V4Look.faceLight < V4Look.faceShade)
        #expect(V4TileLook.cardStack.count == 5)
        #expect(V4TileLook.cardStack.contains { $0.inset })
        let home = try Self.source("V4Home.swift")
        #expect(home.contains(".v4TileSurface()"))
        #expect(home.contains(".v4ReadySurface()"))
        #expect(!home.contains(".rRaised(V4Look.tileRadius)"))
    }

    /// N9 ("we need the play button to be blue as well"): the ready card's play well is lit like the +.
    @Test func thePlayWellIsLit() throws {
        let home = try Self.source("V4Home.swift")
        #expect(home.contains("V4Well(size: V4Look.playWell, lit: true)"))
        let look = try Self.source("V4Look.swift")
        #expect(look.contains(".rLit(size / 2)"))
    }

    /// N10 ("the bottom footer ... still look a little fucking weird. We should fix that."): one bar by default,
    /// no second mic, every action labelled, physical wells, and the paper solid before it reaches the bar.
    @Test func thePageFootIsOneBarWithLabelledActions() throws {
        #expect(V4FootLook.current == .one)
        #expect(V4FootLook.current.physicalWells)
        #expect(!V4FootLook.current.chipsInFoot)
        #expect(V4Look.chipHeight < V4Look.barHeight)
        #expect(V4Look.footSolid < 0.55)
        #expect(V4Look.footSolidChips * V4Look.footFadeRest > V4Look.footFadeRest - V4Look.barHeight * 3)
        let page = try Self.source("V4SessionPage.swift")
        #expect(page.contains("endActions"))
        #expect(page.contains("label: \"go over it\""))
        #expect(page.contains("label: \"listen again\""))
    }

    /// S3 A (his decision, 7 Dec: keep the 150 s stop): after 8 s of quiet the bar settles to "still here" and the glow
    /// to a breathing ember, lower but never out; the stop itself is unchanged.
    @Test func aQuietBarSettlesAndTheStopStaysAt150() throws {
        #expect(DemoVoiceSession.settleAfter == 8)
        #expect(DemoVoiceSession.settleAfter < 150 - DemoVoiceSession.quietWarning)
        #expect(V4Look.emberLow > 0)
        #expect(V4Look.emberLow < V4Look.emberHigh)
        #expect(V4Look.emberHigh < 1)
        let bar = try Self.source("V4Bar.swift")
        #expect(bar.contains("still here · "))
        #expect(bar.contains("V4EmberBreath(on: run.settled"))
        let session = try Self.source("DemoVoiceSession.swift")
        #expect(session.contains("settled = quiet > Self.settleAfter"))
        #expect(session.contains("return 150"))
    }

    /// N11 / 77: his voice is drawn in the heat map when he talks back, both readings behind one switch, the glow by
    /// default; Retro's own turn keeps today's bars.
    @Test func hisVoiceIsDrawnInTheHeatMap() throws {
        #expect(V4HeatLook.current == .glow)
        #expect(V4HeatLook.glow.glows)
        #expect(!V4HeatLook.row.glows)
        #expect(V4Look.heatRowWidth > V4Look.group)
        let bar = try Self.source("V4Bar.swift")
        #expect(bar.contains(".rListeningGlow(heatGlows"))
        #expect(bar.contains("RVoiceHeatRow(level:"))
        #expect(bar.contains("!heatLook.glows && run.pill == .listening"))
    }

    /// F3: a frame never reported still gives the page somewhere on screen to go.
    @Test func aMissingTileFrameFallsBackToTheMiddle() {
        let fallback = TalkPage.fallback
        #expect(fallback.width > 0)
        #expect(fallback.height == V4Look.tileHeight)
    }
}
#endif
