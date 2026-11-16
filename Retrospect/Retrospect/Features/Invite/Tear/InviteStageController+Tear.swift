//
//  InviteStageController+Tear.swift
//  TEAR.motion: the controller drives the tear's physics (TearSimulation). The page lays the ticket
//  out (`placeTear`), runs a clock only while the tear moves (`advanceTear`), and draws `tearFrame`.
//  The finger, the commit, the model's answer (the rip, or a spring back) and VoiceOver's action are
//  fed in here; the haptics fire from the simulation's own events, on the frame each one happens.
//  Under Reduce Motion there is no simulation: the hold, its ticks and the cross-fade stay as they were.
//
import CoreGraphics
import Foundation

extension InviteStageController {
    /// The ticket's size is known (or changed), and whether motion is on.
    func placeTear(_: TicketGeometry, reduceMotion _: Bool) {
        // change 41 (F206, F207): the tear is drawn by TicketStage's strips from the finger's progress, never a
        // per-frame simulation (which ran at 6 fps on the phone), so no simulation is placed
        tear = nil
        tearFrame = nil
        handleFinger = nil
        moving = false
    }

    /// One display frame: the paper catches up with the clock.
    func advanceTear() {
        guard stillTear == 0, var sim = tear else { return }
        sim.advance(to: clock(), catchUp: TearSimulation.catchUp)
        publish(sim)
    }

    /// Where the handle sits: under the finger while it drags (1:1), riding the run once committed.
    func handleX(width: CGFloat) -> CGFloat {
        if let handleFinger {
            return min(max(handleFinger, 0), width)
        }
        return tearProgress * width
    }

    // MARK: Inputs (called by the controller's own drag, commit, spring-back and action)

    func tearTouched(x: CGFloat, dy: CGFloat) {
        update { $0.touch(x: x, dy: dy) }
    }

    func tearReleased(velocity: CGFloat) {
        update { $0.commit(velocity: velocity) }
    }

    func tearSprangBack() {
        update { $0.springBack() }
    }

    func tearRunsByItself() {
        update { $0.autoRun() }
    }

    /// The model moved on: the redeem's answer snaps the last bridge; a new ticket starts whole.
    func tearPhaseChanged() {
        switch model.phase {
        case .torn:
            if let tear, tear.isSeparated || tear.ripIsPending {
                break // already snapped (or snapping on the last bridge): a repeat is not a second rip
            }
            if let tear, stillTear == 0, tear.isRunning || tear.phase == .sealing {
                update { $0.rip() }
            } else if !ripped {
                // the strips (change 41), Reduce Motion, a still, or a late redeem after the paper went whole:
                // the drawing shows it, and the rip lands with it, once (the torn phase seen again is no second rip)
                ripped = true
                restartTear()
                rips += 1
            }
        case .typed, .printing, .promise, .signingIn, .waiting:
            ripped = false
            restartTear()
        default:
            break
        }
    }

    // MARK: Plumbing

    /// The paper whole and still again (a new ticket, or the torn state drawn without the physics).
    private func restartTear() {
        guard stillTear == 0, let tear, tear.phase != .idle else { return }
        let fresh = TearSimulation(width: tear.perforation.width, perforationY: tear.perforationY, stubHeight: tear.stubHeight, dropGap: tear.dropGap)
        self.tear = fresh
        heard = 0
        tearFrame = fresh.frame
        handleFinger = nil
        moving = false
    }

    private func update(_ change: (inout TearSimulation) -> Void) {
        guard stillTear == 0, var sim = tear else { return }
        sim.advance(to: clock(), catchUp: TearSimulation.catchUp)
        change(&sim)
        publish(sim)
    }

    private func publish(_ sim: TearSimulation) {
        let fresh = sim.events.dropFirst(min(heard, sim.events.count))
        for (event, _) in fresh {
            switch event {
            case .tick: clicks += 1
            case .rip: rips += 1
            case .land: stubLandings += 1
            case .touchDown, .commit, .springBack: break
            }
        }
        heard = sim.events.count
        tear = sim
        tearFrame = sim.frame
        handleFinger = sim.isRunning || sim.phase == .sealing ? sim.finger : nil
        moving = !sim.isAtRest
    }

    static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) * 1e-18 // literal-ok: attoseconds to seconds
    }
}
