import CoreGraphics
import Foundation
@testable import Retrospect
import Testing

/// F319: the stub is one unbroken sheet at every moment of the peel and the fall. Every strip's left top corner
/// sits on the next strip's hinge, whatever the tear point and however far the stub has fallen; before, mid-fall
/// the strips came apart (a staircase along the torn edge, hairline seams between strips).
@MainActor
struct TicketStripPoseTests {
    private let geometry = TicketGeometry(width: 354, compact: false)

    /// Where a strip's hinge (its right top corner) and its left top corner are on the page.
    private func corners(_ index: Int, tearX: CGFloat, fall: CGFloat) -> (hinge: CGPoint, left: CGPoint) {
        let width = geometry.width / CGFloat(TicketStage.strips)
        let pose = TicketStage.pose(strip: index, geometry: geometry, tearX: tearX, fall: fall)
        let hinge = CGPoint(x: CGFloat(index + 1) * width + pose.offset.width, y: geometry.perforationY + pose.offset.height)
        let angle = pose.angle * .pi / 180
        // the strip's top edge runs left from its hinge, turned by the strip's angle (clockwise positive)
        let left = CGPoint(x: hinge.x - width * cos(angle), y: hinge.y - width * sin(angle))
        return (hinge, left)
    }

    @Test("the strips meet end to end through the peel, the spring back and the whole fall")
    func sheetIsUnbroken() {
        for tearX in [0, 90, 220, 354] as [CGFloat] {
            for fall in [0, 0.1, 0.35, 0.5, 0.8, 1] as [CGFloat] {
                for index in 1 ..< TicketStage.strips {
                    let here = corners(index, tearX: tearX, fall: fall)
                    let before = corners(index - 1, tearX: tearX, fall: fall)
                    let gap = hypot(here.left.x - before.hinge.x, here.left.y - before.hinge.y)
                    #expect(gap < 0.05, "strip \(index) is \(gap)pt off its neighbour at tear \(tearX), fall \(fall)")
                }
            }
        }
    }

    @Test("joined and untorn the strips lie where they are drawn; fallen they are the one kept pose, 72 below at -14.8 degrees")
    func restPoses() {
        for index in [0, 40, 95] {
            #expect(TicketStage.pose(strip: index, geometry: geometry, tearX: 0, fall: 0) == .init(angle: 0, offset: .zero))
            let kept = TicketStage.pose(strip: index, geometry: geometry, tearX: 200, fall: 1)
            #expect(abs(kept.angle - TicketStage.fallenAngle) < 0.0001)
            #expect(kept.curl == 0)
            // the kept pose does not depend on where the tear was let go
            let other = TicketStage.pose(strip: index, geometry: geometry, tearX: 354, fall: 1)
            #expect(abs(kept.offset.width - other.offset.width) < 0.0001 && abs(kept.offset.height - other.offset.height) < 0.0001)
        }
        // the stub's centre drops exactly the gap
        let centreStrip = TicketStage.strips / 2 - 1
        let width = geometry.width / CGFloat(TicketStage.strips)
        let kept = TicketStage.pose(strip: centreStrip, geometry: geometry, tearX: 354, fall: 1)
        let hingeX = CGFloat(centreStrip + 1) * width
        #expect(abs(hingeX - geometry.width / 2) < 0.001)
        let halfStub = (geometry.height - geometry.perforationY) / 2
        let angle = TicketStage.fallenAngle * .pi / 180
        #expect(abs(kept.offset.height - (TicketStage.dropGap(compact: false) + halfStub - halfStub * cos(angle))) < 0.001)
    }

    @Test("mid-tear the torn length curls down behind the tear point and the rest stays flat")
    func peel() {
        let tearX: CGFloat = 200
        let torn = TicketStage.pose(strip: 10, geometry: geometry, tearX: tearX, fall: 0)
        #expect(torn.angle < 0 && torn.offset.height > 0 && torn.curl > 0)
        let attached = TicketStage.pose(strip: 80, geometry: geometry, tearX: tearX, fall: 0)
        #expect(attached == .init(angle: 0, offset: .zero))
    }
}
