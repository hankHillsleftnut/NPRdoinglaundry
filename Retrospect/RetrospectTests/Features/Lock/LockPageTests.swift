//
//  LockPageTests.swift
//  F570: the lock page's states and words, and the mixing of an orb's baked softness levels. All pure.
//
import CoreGraphics
import Foundation
import QuartzCore
@testable import Retrospect
import SwiftUI
import Testing

struct LockPageTests {
    @Test("each answer from the phone is one state of the page: yes opens, a no says so, a cancel does not")
    func statusAfterAnAnswer() {
        #expect(AppLockScreen.Status.after(.unlock) == .opening)
        #expect(AppLockScreen.Status.after(.failed) == .missed(line: true))
        #expect(AppLockScreen.Status.after(.rest) == .missed(line: false))
        // not in front yet: the page stays as it is and asks again
        #expect(AppLockScreen.Status.after(.askWhenActive) == nil)
    }

    @Test("the map follows the page: asleep, looking (no creep under the passcode page), missed, opening")
    func momentForAStatus() {
        #expect(AppLockScreen.Status.idle.moment(.faceID) == .asleep)
        #expect(AppLockScreen.Status.scanning.moment(.faceID) == .looking(creeps: true))
        #expect(AppLockScreen.Status.scanning.moment(.touchID) == .looking(creeps: true))
        #expect(AppLockScreen.Status.scanning.moment(.passcode) == .looking(creeps: false))
        #expect(AppLockScreen.Status.missed(line: true).moment(.faceID) == .missed)
        #expect(AppLockScreen.Status.missed(line: false).moment(.faceID) == .missed)
        #expect(AppLockScreen.Status.opening.moment(.passcode) == .opening)
        // r5.1 §6: put away as the app left, the page goes back to rest out of sight
        #expect(AppLockScreen.Status.away.moment(.faceID) == .reset)
        #expect(AppLockScreen.Status.missed(line: false).isMissed && !AppLockScreen.Status.away.isMissed)
    }

    @Test("r5.1 §6: back to rest out of sight is a fresh lock: lit, asleep, the camera in place, nothing moving")
    func restWhileAway() {
        var script = LockMapScript(at: 0, launch: true, reduceMotion: false)
        script.scan(at: 1)
        script.miss(at: 1.4)
        script.rest()
        let now = script.sample(at: 1.5)
        #expect(now.travel == 0 && now.waking == 0 && now.lit == 1 && now.name == 1 && now.presence == 1)
        #expect(script.isAtRest(at: 1.5))
        // the return's first look stirs as a first look does, not as a retry
        var fresh = LockMapScript(at: 0, launch: false, reduceMotion: false)
        fresh.scan(at: 2)
        script.scan(at: 2)
        #expect(abs(script.sample(at: 2.3).waking - fresh.sample(at: 2.3).waking) < 1e-9)
    }

    @Test("r5.1 §2.4: the name's bitmap sits on device pixels on every phone width")
    @MainActor
    func nameOnDevicePixels() {
        let phones = [(375.0, 667.0, 2.0), (390, 844, 3), (393, 852, 3), (402, 874, 3), (414, 896, 2), (440, 956, 3), (320, 700, 2)]
        for (width, height, scale) in phones {
            let layout = LockMapLayout(size: CGSize(width: width, height: height), displayScale: scale)
            let name = LockNameLayers()
            name.place(axis: Double(layout.centre.x), baseline: layout.nameBaseline, pixel: layout.pixel)
            let frame = name.container.frame
            for edge in [frame.minX, frame.minY, frame.width, frame.height] {
                #expect(abs(edge * scale - (edge * scale).rounded()) < 1e-9)
            }
            #expect(Int((frame.width * scale).rounded()) % 2 == 0)
        }
    }

    @Test("r5.2 §2.2.1: the mark in the disc is the way the phone asks; a passcode-only phone keeps Face ID's page")
    func markForTheMethod() {
        #expect(LockMarkKind(.faceID) == .face)
        #expect(LockMarkKind(.touchID) == .touch)
        #expect(LockMarkKind(.opticID) == .optic)
        #expect(LockMarkKind(.passcode) == .face)
    }

    @Test("r5.2 §2.2.1: every mark sits on the 56 grid inside its box, Touch ID narrower than Face ID")
    func marksOnTheGrid() {
        let box = CGRect(x: 0, y: 0, width: 56, height: 56)
        let face = LockMarkShape(kind: .face).path(in: box).boundingRect
        let touch = LockMarkShape(kind: .touch).path(in: box).boundingRect
        let optic = LockMarkShape(kind: .optic).path(in: box).boundingRect
        for mark in [face, touch, optic] {
            #expect(box.insetBy(dx: 3, dy: 3).contains(mark))
        }
        // Face ID spans 4 to 52 (48 + the stroke = 51), Touch ID 7 to 49 (42 + the stroke = 45)
        #expect(abs(face.width - 48) < 0.01 && abs(touch.width - 42) < 0.01)
        // Optic ID: the frame's arcs reach 23 out from the middle on the axes' sides only as far as 23 × cos 15°
        #expect(abs(optic.midX - 28) < 0.01 && abs(optic.midY - 28) < 0.01)
    }

    @Test("r5.2 §6.2.1: Accessibility 2 on a window 700 pt high or more, XXX Large under that")
    func textCap() {
        #expect(AppLockScreen.textCap.largest(height: 667) == .xxxLarge)
        #expect(AppLockScreen.textCap.largest(height: 852) == .accessibility2)
        #expect(AppLockScreen.textCap.largest(height: 700) == .accessibility2)
        // before the window is measured, the tall cap
        #expect(AppLockScreen.textCap.largest(height: 0) == .accessibility2)
    }

    @Test("r5.2 §2.4: dark's lip is one device pixel deep")
    func darkLip() {
        #expect(LockNamePicture.Press.recessedDark(pixel: 1.0 / 3).lipDrop == 1.0 / 3)
        #expect(LockNamePicture.Press.recessedDark(pixel: 0.5).lipDrop == 0.5)
        #expect(LockNamePicture.Press.recessed.innerDrop == 0.95)
    }

    @Test("F647, r5.1 §6: an iPad window fits the map to its width and height, from 0.8 to 1.4; a phone scales with its width")
    func iPadScale() {
        // the spec's §6.1 rows: 11-inch landscape 0.979, upright capped at 1.4; a 320-wide Slide Over 0.81
        #expect(abs(LockMapLayout(size: CGSize(width: 1194, height: 834), pad: true).unit - 834.0 / 852) < 1e-9)
        #expect(LockMapLayout(size: CGSize(width: 834, height: 1194), pad: true).unit == 1.4)
        #expect(abs(LockMapLayout(size: CGSize(width: 320, height: 1194), pad: true).unit - 320.0 / 393) < 1e-9)
        #expect(LockMapLayout(size: CGSize(width: 240, height: 600), pad: true).unit == 0.8)
        // a phone is width / 393, even where its height is short (the home-button phone stays 0.954)
        #expect(abs(LockMapLayout(size: CGSize(width: 375, height: 667)).unit - 375.0 / 393) < 1e-9)
    }

    @Test("the miss's words, in Apple's capitals, and what VoiceOver says the page is doing")
    func words() {
        #expect(AppLock.missedLine(.faceID) == "Face ID didn't open it this time.")
        #expect(AppLock.missedLine(.touchID) == "Touch ID didn't open it this time.")
        #expect(AppLock.missedLine(.passcode) == "that didn't open it this time.")
        #expect(AppLock.retry == "try again")
        #expect(AppLock.usePasscode == "use passcode")
        #expect(AppLock.spokenStatus(.faceID) == "Opening with Face ID")
        #expect(AppLock.spokenStatus(.passcode) == "Enter your passcode")
        // the page goes soon after the map has (0.61 s), whatever happens to the map
        #expect(AppLock.openingLimit > 1 && AppLock.openingLimit <= 3)
    }

    // MARK: - Nothing shows through the glass (F508)

    /// How far a point is from a segment.
    private static func distance(from point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> Double {
        let (dx, dy) = (Double(end.x - start.x), Double(end.y - start.y))
        let length = dx * dx + dy * dy
        let along = length > 0 ? min(max((Double(point.x - start.x) * dx + Double(point.y - start.y) * dy) / length, 0), 1) : 0
        return hypot(Double(point.x) - (Double(start.x) + dx * along), Double(point.y) - (Double(start.y) + dy * along))
    }

    @Test(
        "no drawn piece of any line comes within 2.5 pt of any orb's disc, its own or another's, at any moment",
        arguments: [CGSize(width: 375, height: 667), CGSize(width: 393, height: 852), CGSize(width: 402, height: 874), CGSize(width: 440, height: 956)]
    )
    func linesKeepClearOfEveryOrb(size: CGSize) {
        let layout = LockMapLayout(size: size)
        var frame = LockMapFrame(layout: layout)
        var cuts = 0
        for step in 0 ... 2290 {
            let travel = LockMapScript.back + Double(step) * 0.001
            frame.update(.init(travel: travel, waking: 1, lit: 1, presence: 1), layout: layout)
            for index in frame.lines.indices where frame.lines[index].opacity > 0 {
                let line = frame.lines[index]
                let direction = layout.orbs[index].direction
                func point(_ along: Double) -> CGPoint {
                    CGPoint(x: Double(line.start.x) + Double(direction.x) * along, y: Double(line.start.y) + Double(direction.y) * along)
                }
                // what is drawn: the whole line, or the two bars either side of its gap
                let cut = line.gapTo > line.gapFrom
                cuts += cut ? 1 : 0
                let pieces: [(Double, Double)] = cut ? [(0, line.gapFrom), (line.gapTo, line.length)] : [(0, line.length)]
                for (from, to) in pieces where to > from {
                    for other in frame.orbs.indices where frame.orbs[other].scale > 0 {
                        let orb = frame.orbs[other]
                        let keepOut = (layout.orbs[other].diameter / 2 + LockMapLayout.clearance * layout.unit) * orb.scale
                        #expect(Self.distance(from: orb.centre, toSegment: point(from), point(to)) >= keepOut - 1e-6)
                    }
                }
            }
        }
        // the map has one such crossing (the line to the upper-left far orb, under the upper-left inner orb)
        #expect(cuts > 0)
        #expect(layout.orbs.filter { $0.gap != nil }.count == 1)
        #expect(layout.orbs[8].gap != nil && !layout.orbs[8].gapOnOuter)
    }

    // MARK: - Baked softness

    /// The blur a mix of levels looks like: the root of the weighted mean of their squares.
    private static func blur(of mix: LockMapSprites.Softness, sharp: Double, mid: Double, soft: Double) -> Double {
        let total = mix.sharp + mix.mid + mix.soft
        return ((mix.sharp * sharp * sharp + mix.mid * mid * mid + mix.soft * soft * soft) / total).squareRoot()
    }

    @Test("a mix of two baked levels is the blur that was asked for, anywhere between the sharpest and the softest")
    func mixIsTheBlurAskedFor() {
        for (sharp, mid, soft) in [(0.0, 6.0, 12.0), (1.5, 6.0, 11.5), (0.0, 3.2, 7.1)] {
            for step in 0 ... 100 {
                let wanted = sharp + (soft - sharp) * Double(step) / 100
                let mix = LockMapSprites.mix(wanted: wanted, sharp: sharp, mid: mid, soft: soft, softReady: true)
                #expect(abs(Self.blur(of: mix, sharp: sharp, mid: mid, soft: soft) - wanted) < 1e-9)
                // never more than two levels at once, and none past full
                #expect([mix.sharp, mix.mid, mix.soft].filter { $0 > 0 }.count <= 2)
                #expect(max(mix.sharp, mix.mid, mix.soft) <= 1)
            }
        }
    }

    @Test("at rest an orb is its sharp bitmap alone; past the softest it is the soft one alone")
    func mixAtTheEnds() {
        #expect(LockMapSprites.mix(wanted: 0, sharp: 0, mid: 6, soft: 12, softReady: true) == .init(sharp: 1, mid: 0, soft: 0))
        // a far orb at rest: Paper's 1.5 is baked into its sharp level
        #expect(LockMapSprites.mix(wanted: 1.5, sharp: 1.5, mid: 6, soft: 12, softReady: true) == .init(sharp: 1, mid: 0, soft: 0))
        #expect(LockMapSprites.mix(wanted: 20, sharp: 0, mid: 6, soft: 12, softReady: true) == .init(sharp: 0, mid: 0, soft: 1))
        #expect(LockMapSprites.mix(wanted: 6, sharp: 0, mid: 6, soft: 12, softReady: true) == .init(sharp: 0, mid: 1, soft: 0))
    }

    @Test("a cross-fade keeps the orb's weight: the pair is lifted mid-fade, by an eighth at most, and never steps")
    func mixKeepsWeight() {
        var last = LockMapSprites.mix(wanted: 0, sharp: 0, mid: 6, soft: 12, softReady: true)
        for step in 1 ... 1200 {
            let mix = LockMapSprites.mix(wanted: Double(step) / 100, sharp: 0, mid: 6, soft: 12, softReady: true)
            let total = mix.sharp + mix.mid + mix.soft
            #expect(total >= 1 - 1e-12 && total <= 1 / (1 - LockMapSprites.crossFadeDip / 4) + 1e-12)
            #expect(abs(mix.sharp - last.sharp) < 0.02 && abs(mix.mid - last.mid) < 0.02 && abs(mix.soft - last.soft) < 0.02)
            last = mix
        }
    }

    @Test("until the soft bitmaps have been rendered, the sharp one stands in")
    func mixBeforeTheSoftLevels() {
        #expect(LockMapSprites.mix(wanted: 9, sharp: 0, mid: 6, soft: 12, softReady: false) == .init(sharp: 1, mid: 0, soft: 0))
    }
}
