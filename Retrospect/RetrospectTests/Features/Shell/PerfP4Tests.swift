//
//  PerfP4Tests.swift
//  Perf batch P4 and F381 (16 Nov): the rules behind the edge that washed the canvas lighter, and behind a swipe that
//  no longer rebuilds the pages. Pure where they can be; the material itself is checked on a real effect view.
//
import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

@MainActor
struct PerfP4Tests {

    // MARK: - F381

    /// A material in a window of its own, laid out as an edge's step is.
    private func material(_ style: UIUserInterfaceStyle) -> (view: RPlainBlurView, window: UIWindow) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        window.overrideUserInterfaceStyle = style
        let view = RPlainBlurView(effect: UIBlurEffect(style: RBlurStepView.material(for: style)))
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        return (view, window)
    }

    @Test(
        "F381: an edge that only blurs has no colour plate left, so it never washes the canvas lighter (he asked twice: F349, F357)",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func onlyBlurMeansNoPlate(style: UIUserInterfaceStyle) throws {
        let (view, window) = material(style)
        defer { window.isHidden = true }
        let backdrop = try #require(view.subviews.first?.layer)
        // only where this iOS lets the filters be read at all; anywhere else the plain material is kept whole
        guard RPlainBlurView.filterNames(backdrop) == [RPlainBlurView.blurFilter] else { return }
        // the dark blur's plate is grey 0.11 at 0.73: over the canvas (21) it reads 26, the wash he saw
        #expect(view.subviews.dropFirst().allSatisfy { $0.backgroundColor == .clear })
    }

    @Test("F381: a plate UIKit colours again after the filters are down to the blur is cleared again")
    func platesStayClear() throws {
        let (view, window) = material(.dark)
        defer { window.isHidden = true }
        let backdrop = try #require(view.subviews.first?.layer)
        guard RPlainBlurView.filterNames(backdrop) == [RPlainBlurView.blurFilter] else { return }
        let plates = Array(view.subviews.dropFirst())
        plates.forEach { $0.backgroundColor = UIColor(white: 0.11, alpha: 0.73) }
        view.neutralise()
        #expect(plates.allSatisfy { $0.backgroundColor == .clear })
        // and a new material is taken down to the blur and cleared the same way
        view.effect = UIBlurEffect(style: .dark)
        view.layoutIfNeeded()
        #expect(view.subviews.dropFirst().allSatisfy { $0.backgroundColor == .clear })
    }

    @Test("F381: a material whose filters can't be read keeps its plates (the plain material, never half of one)")
    func unreadableKeepsPlates() {
        let plate = UIView()
        plate.backgroundColor = .systemPink
        let unreadable = CALayer()
        #expect(!RPlainBlurView.keepOnlyBlur(unreadable))
        RPlainBlurView.neutralise(plates: { [plate] }, backdrop: unreadable)
        #expect(plate.backgroundColor == .systemPink)
    }

    // MARK: - A4

    @Test("F555 + A4: the material is laid whenever rows are, or can come, under the edge; unknown keeps it")
    func materialWhereSomethingIsUnder() {
        #expect(REdgeAnchoredModifier.blurs(active: true, colourOnly: false, rowsUnder: true))
        #expect(REdgeAnchoredModifier.blurs(active: true, colourOnly: false, rowsUnder: nil))
        #expect(!REdgeAnchoredModifier.blurs(active: true, colourOnly: false, rowsUnder: false), "a page standing still pays nothing")
        #expect(!REdgeAnchoredModifier.blurs(active: false, colourOnly: false, rowsUnder: true))
        #expect(!REdgeAnchoredModifier.blurs(active: true, colourOnly: true, rowsUnder: true), "Reduce Transparency keeps colour")
    }

    @Test("A4: rows run past their room when they are taller than it less its insets; no size yet is unknown")
    func overflow() {
        #expect(REdgeAnchoredModifier.overflow(content: 900, container: 800, insets: 100) == true)
        #expect(REdgeAnchoredModifier.overflow(content: 700, container: 800, insets: 100) == false)
        // a short thread that fills its room exactly does not overflow
        #expect(REdgeAnchoredModifier.overflow(content: 700.2, container: 800, insets: 100) == false)
        #expect(REdgeAnchoredModifier.overflow(content: 0, container: 0, insets: 0) == nil)
    }

    @Test("F555: something is under the band when the rows overflow, the page is scrolled, or it is rubber-banding")
    func rowsUnderTheBand() {
        func under(content: CGFloat, offset: CGFloat) -> Bool? {
            REdgeAnchoredModifier.rowsUnder(content: content, container: 800, insets: 100, offset: offset)
        }
        // a page that fits, at rest: nothing under either edge
        #expect(under(content: 500, offset: 0) == false)
        #expect(under(content: 500, offset: 0.2) == false, "a sub-pixel settle is still at rest")
        // the same page pulled up or down: its rows pass under the top, or behind the tabs
        #expect(under(content: 500, offset: 30) == true)
        #expect(under(content: 500, offset: -30) == true)
        // a page with more than fits: always, at rest too (rows already run on behind the tabs)
        #expect(under(content: 900, offset: 0) == true)
        #expect(under(content: 900, offset: 240) == true)
        #expect(REdgeAnchoredModifier.rowsUnder(content: 0, container: 0, insets: 0, offset: 0) == nil, "no size yet is unknown")
    }

    @Test("F556: every tab page's first element rests where the top band turns clear")
    func oneRestingLine() throws {
        #expect(REdgeAnchor.firstRowRest == REdgeAnchor.clear(.top))
        #expect(REdgeAnchor(outside: 103).height(.top) == 103 + REdgeAnchor.firstRowRest)
        // each page really uses the line and the shell's canvas (the live goals tab was missed once: it is
        // GoalsReadPage, not the sample shell's GoalsPage); the journal keeps its own surface under the drawer
        let files = ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot)
        let pages = [
            "Features/Podcasts/PodcastsPage.swift", "Features/Goals/GoalsPage.swift",
            "Features/Goals/GoalsReadPage.swift", "Features/You/YouPage.swift",
        ]
        for path in pages {
            let code = try ReleaseRouteTableTests.stripped(#require(files.first { $0.path == path }).text)
            #expect(code.contains(".padding(.top, REdgeAnchor.firstRowRest)"), "\(path) rests its first row on the line")
            #expect(code.contains(".shellPageCanvas()"), "\(path) leaves its canvas to the shell")
            // N1.2 (V1 A): podcasts tells its bottom edge the room it runs on under in the shell (`bottomInset:`)
            #expect(code.contains(".rPageEdges()") || code.contains(".rPageEdges(bottomInset:"), "\(path) keeps its edges on by the one rule")
        }
        let journal = try ReleaseRouteTableTests.stripped(#require(files.first { $0.path == "Features/Journal/JournalPage/JournalPage.swift" }).text)
        #expect(journal.contains(".padding(.top, REdgeAnchor.firstRowRest)"))
    }

    // MARK: - A1, A2

    @Test("A1: the pages' words to the shell are the same closures always, and reach the shell")
    func stableWords() {
        let model = ShellModel()
        let motion = ShellMotion()
        motion.model = model
        var turned: [RTab] = []
        motion.turnTo = { turned.append($0) }

        motion.reportDrawerFoot(ShellDrawerFoot(offset: 10, travel: 328, depth: 1, corner: 55))
        #expect(motion.drawerFoot?.offset == 10)
        motion.reportDrawerFoot(nil)
        #expect(motion.drawerFoot == nil)
        motion.reportJournalLift(72)
        #expect(motion.journalLift == 72)
        motion.reportFirstHome(true)
        #expect(model.firstHomeShowing)
        motion.selectTab(.you)
        #expect(turned == [.you])
        // a later turn handed over by the shell is the one called: the closure the pages hold never changes
        motion.turnTo = { _ in turned.append(.goals) }
        motion.selectTab(.you)
        #expect(turned == [.you, .goals])
    }

    @Test("A1: a drag the system took away lets the strip go where it is")
    func cancel() {
        let motion = ShellMotion()
        motion.pull = -120
        motion.paging = true
        motion.cancel()
        #expect(motion.pull == 0)
        #expect(!motion.paging)
    }

    // MARK: - A11, A18

    @Test("A11: a scaled size is the system's own, worked out once")
    func scaledSizes() {
        let style = RTextStyle.messageMine
        let traits = UITraitCollection(preferredContentSizeCategory: .extraExtraLarge)
        let expected = UIFontMetrics(forTextStyle: style.relativeTo.uiTextStyleForTests).scaledValue(for: style.size, compatibleWith: traits)
        #expect(style.scaledSize(at: .xxLarge) == expected)
        let count = RTypeCache.scaledCount
        #expect(style.scaledSize(at: .xxLarge) == expected)
        #expect(RTypeCache.scaledCount == count)
        // another text size is its own answer
        #expect(style.scaledSize(at: .xSmall) < expected)
    }

    @Test("A18: the self-writing placeholder's clock runs only on screen with the app in front")
    func typingClock() {
        #expect(RTypingPrompt.runs(onScreen: true, active: true))
        #expect(!RTypingPrompt.runs(onScreen: false, active: true))
        #expect(!RTypingPrompt.runs(onScreen: true, active: false))
    }
}

private extension Font.TextStyle {
    /// The UIKit text style the scale is taken from (the app's own mapping is private to RType).
    var uiTextStyleForTests: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}
