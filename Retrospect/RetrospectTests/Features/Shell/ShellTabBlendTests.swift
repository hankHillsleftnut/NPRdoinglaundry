@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// TABBAR.blend: the shell's tab edge. Content runs under the bar and dissolves into it: the blur
/// ramps over blur.tabBlend.rise to the tab screens' strength with colour kept, the canvas eases in
/// on gradient.fadeToCanvas to fully opaque at the bar (never a hard edge), drawn with the masked
/// material on every iOS (the system edge lives under the bar, where the bar's canvas would hide it).
/// Tokens are additive: the tab screens' own edge is unchanged for the pages outside the shell.
@MainActor
struct ShellTabBlendTests {
    @Test("F258: the thread is never cut: rows pass under the header and under the tabs, where the page edges soften them")
    func threadClipsHeader() throws {
        let top = RDimension.space8
        let height = RDimension.sizeTouchTarget * 3
        let inset = RDimension.sizeTouchTarget + JournalPage.composerBottomPadding
        let view = JournalPage.threadViewport {
            VStack(spacing: RDimension.space0) {
                Color.clear.frame(height: height)
                    .overlay { Color(red: 1, green: 0, blue: 0).frame(height: height * 3) }
                Color.clear.frame(height: inset)
            }
            .overlay(alignment: .bottom) {
                Color(red: 0, green: 0, blue: 1).frame(height: RDimension.space4)
                    .padding(.bottom, JournalPage.composerBottomPadding)
            }
        }
        .frame(width: 402)
        .padding(.vertical, top)
        .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        func rgb(at y: CGFloat) throws -> [UInt8] {
            let sample = try #require(image.cropping(to: CGRect(x: image.width / 2, y: Int(y), width: 1, height: 1)))
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Array(pixel.prefix(3))
        }
        #expect(try rgb(at: top / 2) == [255, 0, 0], "older rows run on under the header (no hard cut)")
        #expect(try rgb(at: top + height / 2) == [255, 0, 0])
        #expect(try rgb(at: top + height + RDimension.space2) == [255, 0, 0], "the bottom is not clipped at the composer top")
        #expect(try rgb(at: top + height + inset - JournalPage.composerBottomPadding - RDimension.space2) == [0, 0, 255])
        #expect(try rgb(at: top + height + inset + top / 2) == [255, 0, 0], "rows run on under the tabs (no hard cut)")
    }

    @Test("the journal fade spans the composer inset to the tabs and the last reply rests above it")
    func journalComposerInset() throws {
        #expect(JournalPage.composerBottomPadding == RDimension.space4)
        for composerHeight in [RDimension.sizeTouchTarget, RDimension.sizeTouchTarget * 2] {
            let inset = composerHeight + JournalPage.composerBottomPadding
            let layout = RBottomBlurLayout(band: RDimension.blurTabBlendRise, inset: inset)
            // Coordinates relative to the scroll viewport bottom; tabs start at `inset`.
            #expect(layout.offset == inset)
            #expect(layout.height - layout.offset == RDimension.blurTabBlendRise)
            let covered = RProgressiveBlurStyle.tabBarBlend.coveringBottomInset(inset)
            #expect(covered.tint?.endOpacity == RNumber.blurEdgePeakBottom)
            let fadeEnd = try #require(covered.tint?.solidFrom.resolved(in: layout.height)) * layout.height
            #expect(abs(fadeEnd - RDimension.blurTabBlendRise) < 0.001)
            let lastRowBottom = -layout.restMargin - RDimension.space6
            let composerTop = inset - JournalPage.composerBottomPadding - composerHeight
            #expect(lastRowBottom < composerTop)
            #expect(inset - lastRowBottom >= RDimension.space4)
            #expect(lastRowBottom <= layout.offset - layout.height)
        }
    }

    @Test("the blend is anchored to the screen's bottom, over the 64 ramp, at the tab screens' blur, colour unchanged (F177, F241)")
    func rise() {
        let blend = RProgressiveBlurStyle.tabBarBlend
        #expect(blend.edge == .bottom)
        #expect(blend.anchorsToScreen)
        #expect(blend.band == RDimension.blurEdgeRamp)
        #expect(blend.maxRadius == RDimension.blurTabMax)
        #expect(blend.saturation == RNumber.blurTabSaturation)
        #expect(blend.saturation == 1, "the blur never changes the colour under it (F241)")
        #expect(blend.underPageInsets, "the composer and the mini-player float over the band")
    }

    @Test("inside the shell the tab edge becomes the shell's; nothing else does, and outside it stays itself")
    func inShell() {
        #expect(RProgressiveBlurStyle.tabEdge.inShell(.tabBarBlend) == .tabBarBlend)
        #expect(RProgressiveBlurStyle.tabEdge.inShell(nil) == .tabEdge)
        for other in [RProgressiveBlurStyle.journalTop, .transcriptTop, .transcriptBottom, .drawerFoot, .tabBarBlend] {
            #expect(other.inShell(.tabBarBlend) == other)
        }
        var tweaked = RProgressiveBlurStyle.tabEdge
        tweaked.band += 1
        #expect(tweaked.inShell(.tabBarBlend) == tweaked, "a page's own variant of the edge is its own")
    }

    @Test("the canvas eases in and is never solid, so rows stay barely visible behind the bar")
    func tint() throws {
        let tint = try #require(RProgressiveBlurStyle.tabBarBlend.tint)
        #expect(tint.start == RColor.backgroundCanvas)
        #expect(tint.end == RColor.backgroundCanvas)
        #expect(tint.startOpacity == 0)
        #expect(tint.endOpacity == RNumber.blurEdgePeakBottom)
        #expect(tint.endOpacity < 1)
        #expect(tint.from.resolved(in: RDimension.blurTabBlendRise) == 0)
        #expect(tint.solidFrom.resolved(in: RDimension.blurTabBlendRise) == 1)
        #expect(tint.curve == .fadeToCanvas)
    }

    @Test("gradient.fadeToCanvas: 13 stops, 0 to 1, never stepping back, eased at both ends")
    func fadeToCanvas() throws {
        let stops = RTintCurve.fadeToCanvas.stops
        #expect(stops.count == 13)
        #expect(stops.first == 0)
        #expect(stops.last == 1)
        for (earlier, later) in zip(stops, stops.dropFirst()) {
            #expect(later > earlier)
        }
        // eased: the first and last steps are the smallest, the middle step the largest
        let steps = zip(stops, stops.dropFirst()).map { $1 - $0 }
        let middle = try #require(steps.max())
        #expect(steps[0] < middle && steps[steps.count - 1] < middle)
        #expect(steps[0] < steps[1] && steps[steps.count - 1] < steps[steps.count - 2])
        #expect(RTintCurve.straight.stops == [0, 1])
    }

    @Test("the pages' own tab edge is unchanged, and the shell's override is off outside the shell")
    func tabEdgeUnchanged() {
        let edge = RProgressiveBlurStyle.tabEdge
        #expect(edge.band == 70)
        #expect(edge.bandCompact == 60)
        #expect(edge.maxRadius == 14)
        #expect(edge.tint?.endOpacity == RNumber.opacityDisabled)
        #expect(edge.tint?.curve == .straight)
        #expect(!edge.maskedBlur)
        #expect(edge != .tabBarBlend)
        #expect(EnvironmentValues().rShellTabEdge == nil)
    }

    @Test("N1.2 glass foot: clear above the mini-player, then one ramp over the whole foot to peakFoot at the screen's edge")
    func glassFoot() throws {
        // podcasts in the shell: the page runs on under the bar (given), the mini-player's room is the safe area
        let miniPlayerRoom = RDimension.sizeTouchTarget + RDimension.space8
        let barRoom = RDimension.space12 + RDimension.space8
        let anchor = REdgeAnchor(outside: 0, inset: miniPlayerRoom + barRoom)
        let height = anchor.height(.bottom)
        #expect(height == miniPlayerRoom + barRoom + RDimension.blurEdgeClearBottom)
        let glass = RProgressiveBlurStyle.pageBottom(foot: .glass)
        #expect(glass.glassFoot)
        let style = anchor.style(from: glass, ramp: REdgeAnchoredModifier.ramp(glass, colourOnly: false))
        let tint = try #require(style.tint)
        // never held: strongest only at the screen's very edge, and never solid
        #expect(tint.solidFrom.resolved(in: height) == 1)
        #expect(tint.endOpacity == RNumber.blurEdgePeakFoot)
        #expect(RNumber.blurEdgePeakFoot < RNumber.blurEdgePeakBottom)
        // the top keeps its 64 ramp
        #expect(REdgeAnchor.ramp(.top) == RDimension.blurEdgeRamp)
    }

    @Test("N1.2 is podcasts' alone: every other page's foot is the plain one, held over the 64 ramp at peakBottom")
    func plainFoot() throws {
        let plain = RProgressiveBlurStyle.pageBottom()
        #expect(plain == .tabBarBlend)
        #expect(!plain.glassFoot)
        #expect(plain.tint?.endOpacity == RNumber.blurEdgePeakBottom)
        #expect(REdgeAnchoredModifier.ramp(plain, colourOnly: false) == RDimension.blurEdgeRamp)
        #expect(REdgeAnchor.ramp(.bottom) == RDimension.blurEdgeRamp)
        let anchor = REdgeAnchor(outside: 94, inset: 76)
        let height = anchor.height(.bottom)
        let tint = try #require(anchor.style(from: plain).tint)
        #expect(abs((1 - tint.solidFrom.resolved(in: height)) * height - (height - RDimension.blurEdgeRamp)) < 0.001, "held to the edge")
        // only podcasts asks for the glass foot
        let files = ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot)
        let glassCallers = files.compactMap { file -> String? in
            let caller = !file.path.hasPrefix("Sandbox/") && file.path != "DesignSystemV2/REdgeAnchor.swift"
            return caller && ReleaseRouteTableTests.stripped(file.text).contains("foot: .glass") ? file.path : nil
        }
        #expect(glassCallers == ["Features/Podcasts/PodcastsPage.swift"])
    }

    @Test("N1.2: Reduce Transparency turns the glass foot solid as before, Increase Contrast draws the plain foot")
    func glassFootAccessibility() {
        let glass = RProgressiveBlurStyle.pageBottom(foot: .glass)
        #expect(REdgeAnchoredModifier.ramp(glass, colourOnly: true) == RDimension.blurEdgeRamp, "colour alone: held, then opaque")
        #expect(REdgeAnchoredModifier.ramp(glass, colourOnly: false) == .infinity)
        let contrast = REdgeAnchoredModifier.drawn(glass, increasedContrast: true)
        #expect(contrast == .pageBottom())
        #expect(contrast.tint?.endOpacity == RNumber.blurEdgePeakBottom)
        #expect(REdgeAnchoredModifier.drawn(glass, increasedContrast: false) == glass)
        let underlay = RProgressiveBlurStyle.pageBottom(tint: RColor.backgroundUnderlay, foot: .glass)
        #expect(REdgeAnchoredModifier.drawn(underlay, increasedContrast: true) == .pageBottom(tint: RColor.backgroundUnderlay))
    }
}
