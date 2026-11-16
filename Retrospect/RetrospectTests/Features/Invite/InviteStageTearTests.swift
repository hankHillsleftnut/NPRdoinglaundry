import CoreGraphics
@testable import Retrospect
import Testing

/// Change 41 (F206, F207, F214): today's tear, smoothed. TicketStage draws the stub's strips from the
/// finger's progress, so the controller places no simulation and runs no clock. The haptics come from
/// the finger itself (a click per hole it passes), the redeem's answer (one rip per tear) and the rise
/// (the whoosh, Core Haptics, played by the screen). Reduce Motion keeps the two-state tear.
@MainActor
struct InviteStageTearTests {
    private let geometry = TicketGeometry(width: 354, compact: false)

    /// The model holds at `.torn` (its 0.9 s beat never ends), so the test sees the rip arrive.
    private static let holdAtTorn: @Sendable (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }

    private func make(reduceMotion: Bool = false) -> (InviteStageController, InviteModel, ScriptedInviteSource) {
        let source = ScriptedInviteSource()
        let model = InviteModel(
            phase: .ready, source: source, signIn: source, preview: SampleInvite.face, face: SampleInvite.face,
            firstName: "sam", sleep: Self.holdAtTorn
        )
        let stage = InviteStageController(model: model)
        stage.placeTear(geometry, reduceMotion: reduceMotion)
        return (stage, model, source)
    }

    /// A finger run to `share` of the line, less than a hole per step and each step longer apart than the
    /// tick gap (the clicks are throttled on the real clock), so every hole passed is felt.
    private func drag(_ stage: InviteStageController, to share: CGFloat) async {
        let steps = TearMath.holeCount
        for step in 0 ... steps {
            stage.dragChanged(x: share * geometry.width * CGFloat(step) / CGFloat(steps), dy: 6, width: geometry.width)
            try? await Task.sleep(for: TearMath.tickGap + .milliseconds(5))
        }
    }

    private func waitForTorn(_ model: InviteModel) async {
        for _ in 0 ..< 200 where model.phase != .torn {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("a committed tear clicks hole by hole, runs to the end, and rips once on the redeem's answer, with no simulation")
    func committedTear() async {
        let (stage, model, source) = make()
        #expect(stage.tearFrame == nil) // the strips draw the paper; no simulated frame
        #expect(!stage.moving) // and no clock
        await drag(stage, to: 0.74)
        let holes = TearMath.hiddenHoles(progress: stage.tearProgress)
        #expect(holes >= 15)
        #expect(stage.ticks == 1 + holes) // the touch-down, then a click per hole
        #expect(stage.clicks == 0) // the old simulation's clicks are gone, never doubled
        #expect(stage.rips == 0)
        stage.dragEnded(x: 0.74 * geometry.width, velocity: 120, width: geometry.width)
        #expect(stage.tearProgress == 1) // the rest of the stub peels to the end
        await waitForTorn(model)
        #expect(model.phase == .torn)
        #expect(source.tearCalls == 1)
        stage.phaseChanged(reduceMotion: false)
        #expect(stage.rips == 1) // the snap
        stage.phaseChanged(reduceMotion: false) // the torn phase seen again: no second rip
        #expect(stage.rips == 1)
        #expect(stage.tearFrame == nil)
        #expect(!stage.moving)
        #expect(stage.stubLandings == 0) // the landing is the whoosh's own tap, not a second haptic
    }

    @Test("a short release springs the paper back whole and spends nothing")
    func shortRelease() async {
        let (stage, model, source) = make()
        await drag(stage, to: 0.4)
        #expect(stage.tearProgress > 0)
        stage.dragEnded(x: 0.4 * geometry.width, velocity: 0, width: geometry.width)
        #expect(stage.tearProgress == 0)
        #expect(model.phase == .ready)
        #expect(stage.tearFrame == nil)
        #expect(!stage.moving)
        #expect(stage.rips == 0)
        #expect(source.tearCalls == 0)
    }

    @Test("the handle follows the finger 1:1 while it drags, then rides to the end")
    func handle() async {
        let (stage, _, _) = make()
        await drag(stage, to: 0.5)
        #expect(abs(stage.handleX(width: geometry.width) - 0.5 * geometry.width) < 0.001)
        #expect(stage.handleFinger == nil) // the finger's own progress, never a simulated one
        stage.dragEnded(x: 0.5 * geometry.width, velocity: 900, width: geometry.width)
        #expect(stage.handleX(width: geometry.width) == geometry.width)
    }

    @Test("Reduce Motion: no physics, and the rip lands with the cross-fade on the torn phase")
    func reduceMotion() async {
        let (stage, model, _) = make(reduceMotion: true)
        #expect(stage.tear == nil)
        Task { await stage.tearByAction() } // the model then holds at torn
        await waitForTorn(model)
        stage.phaseChanged(reduceMotion: true)
        #expect(stage.rips == 1)
        #expect(stage.tearFrame == nil)
        #expect(stage.clicks == 0)
    }

    @Test("VoiceOver's 'tear ticket' runs the tear to the end by itself and rips once")
    func voiceOverRuns() async {
        let (stage, model, source) = make()
        Task { await stage.tearByAction() } // the model then holds at torn
        await waitForTorn(model)
        #expect(source.tearCalls == 1)
        #expect(stage.tearProgress == 1)
        #expect(stage.handleX(width: geometry.width) == geometry.width)
        stage.phaseChanged(reduceMotion: false)
        stage.phaseChanged(reduceMotion: false)
        #expect(stage.rips == 1)
    }
}
