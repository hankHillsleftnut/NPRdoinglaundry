//
//  RPageEdgePixelTests.swift
//  Walkthrough 16 Nov (F241, F258): on You search under the tab bar (YO-2 `cited`) the bottom band stopped above
//  the bar and source rows drew sharp under the tab labels; on the journal page alone (JR-1) the band had a hard
//  top line and rows showed sharp below the box. Both used `.tabEdge`, which is only anchored to the screen's foot
//  inside the shell. Every page type now takes the F241 edges (`rPageEdges` / `rInsetEdges`). One pixel test per
//  page type, light and dark, in a real window: a column of content running the page's whole length, read across
//  the bottom edge. Two things must hold:
//  - veiled to the foot: whatever lies under the bar, the box or the controls is nearly the page's surface;
//  - no hard line: from clear to veiled, no step between two rows is more than a small share of the contrast.
//
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

@MainActor
struct RPageEdgePixelTests {
    static let size = CGSize(width: 402, height: 640)
    /// The shell's bar and home indicator under a tab page.
    static let barRoom: CGFloat = 90
    static let box: CGFloat = 56
    /// The content column: 4 in from each side, so the surface is read beside it (x 2) and, on the journal, the
    /// column is read beside the box (x 14: the box starts 24 in).
    static let column: CGFloat = size.width - 8

    enum PageType: String, CaseIterable, CustomTestStringConvertible {
        /// You, goals, podcasts under a tab bar (the launcher's YO-2 shape: the page ends at the bar's top).
        case tabPage
        /// The journal page alone (JR-1): rows rest above the box, and run on under it to the screen's foot.
        case journalAlone
        /// A pushed page (settings, what i know, a goal, a source): rows run to the screen's foot.
        case pushedPage
        /// A sheet's clipped list above fixed controls (the brief sheet, a node's sheet, why this is here).
        case sheetList

        var testDescription: String {
            rawValue
        }
    }

    /// The content: a strong colour against the page in both modes, the page's own length and more.
    private struct Rows: View {
        var body: some View {
            ScrollView {
                RColor.textPrimary
                    .frame(width: RPageEdgePixelTests.column, height: 3000)
                    .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
    }

    private struct Page: View {
        let type: PageType
        /// The page as it was before the fix (`.tabEdge`, the shell's edge only inside the shell): the control.
        var before = false

        var body: some View {
            Group {
                switch type {
                case .tabPage:
                    VStack(spacing: RDimension.space0) {
                        edged(Rows())
                        // the bar's room: the bar draws no plate, so the page must veil what lies here
                        Color.clear.frame(height: RPageEdgePixelTests.barRoom)
                    }
                case .journalAlone:
                    // as JournalPage: the edges on the thread, the box's room as safe area outside them
                    edged(Rows())
                        .safeAreaPadding(.bottom, RPageEdgePixelTests.box + JournalPage.composerBottomPadding)
                        .overlay(alignment: .bottom) {
                            Color.clear
                                .frame(height: RPageEdgePixelTests.box)
                                .rRaised(RDimension.radiusComposer)
                                .padding(.horizontal, RDimension.spaceScreenMargin)
                                .padding(.bottom, JournalPage.composerBottomPadding)
                        }
                case .pushedPage:
                    edged(Rows())
                case .sheetList:
                    VStack(spacing: RDimension.space0) {
                        Rows().clipped().rInsetEdges(surface: RColor.backgroundCanvas)
                        Color.clear.frame(height: RPageEdgePixelTests.barRoom)
                    }
                }
            }
            .background(RColor.backgroundCanvas)
            .ignoresSafeArea()
        }

        @ViewBuilder
        private func edged(_ rows: some View) -> some View {
            if before {
                rows.rProgressiveBlur(.pageTop()).scrollClipDisabled().rProgressiveBlur(.tabEdge)
            } else {
                rows.rPageEdges()
            }
        }
    }

    /// The luma of every row at `x`.
    private func luma(_ page: Page, style: UIUserInterfaceStyle, x: Int) async throws -> [Double] {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: Self.size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: page)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(800))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let cg = try #require(image.cgImage)
        let height = cg.height
        var pixels = [UInt8](repeating: 0, count: height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(x: -x, y: 0, width: cg.width, height: height))
        return (0 ..< height).map { row -> Double in
            let index = row * 4
            return 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])
        }
    }

    /// The rows that must be veiled (under the bar, the box, the controls), and where the edge's ramp runs.
    private func regions(_ type: PageType) -> (veiled: Range<Int>, ramp: Range<Int>) {
        let height = Int(Self.size.height)
        let ramp = Int(RDimension.blurEdgeRamp + RDimension.blurEdgeClearBottom)
        switch type {
        case .tabPage:
            let barTop = height - Int(Self.barRoom)
            return (barTop + 2 ..< height - 2, barTop - ramp - 8 ..< height - 2)
        case .journalAlone:
            // beside the box and below it, to the screen's foot; the ramp from clear to the box's top
            let boxTop = height - Int(Self.box + JournalPage.composerBottomPadding)
            return (boxTop + 2 ..< height - 1, boxTop - ramp - 8 ..< height - 1)
        case .pushedPage:
            return (height - 8 ..< height - 1, height - ramp - 8 ..< height - 1)
        case .sheetList:
            let listFoot = height - Int(Self.barRoom)
            return (listFoot - 3 ..< listFoot - 1, listFoot - Int(RDimension.blurEdgeRamp) - 8 ..< listFoot - 1)
        }
    }

    private func read(_ type: PageType, style: UIUserInterfaceStyle, before: Bool = false) async throws -> (veil: Double, step: Double) {
        let middle = try await luma(Page(type: type, before: before), style: style, x: type == .journalAlone ? 14 : Int(Self.size.width) / 2)
        let beside = try await luma(Page(type: type, before: before), style: style, x: 2)
        let (veiled, ramp) = regions(type)
        // the content at rest, mid page, and the page's surface beside the column at the same rows
        let content = middle[Int(Self.size.height) / 3]
        let surface = beside[Int(Self.size.height) / 3]
        let contrast = abs(content - surface)
        #expect(contrast > 60, "the content stands out from the page (\(content) vs \(surface))")
        let veil = veiled.map { abs(middle[$0] - beside[$0]) / contrast }.max() ?? 1
        let step = ramp.dropLast().map { abs(middle[$0 + 1] - middle[$0]) / contrast }.max() ?? 1
        return (veil, step)
    }

    @Test(
        "every page type: the bottom edge veils the content to the screen's foot, with no hard line",
        arguments: PageType.allCases, [UIUserInterfaceStyle.light, .dark]
    )
    func bottomEdge(type: PageType, style: UIUserInterfaceStyle) async throws {
        let (veil, step) = try await read(type, style: style)
        // a solid block of the text colour the page's whole width is the worst case: real rows show far less.
        // N1.2 (founder 7 Dec, V1 A): the foot is glass. It ramps over its whole height to blur.edge.peakFoot, so
        // the block shows through (56–75% measured), softened and never whole; on the simulator a real card's art
        // reads 0.45 seen just under the mini-player and fades toward the screen's foot. Was < 0.3 at 0.94 (F276).
        #expect(veil < 0.85, "\(type.rawValue): content shows through at \(Int(veil * 100))% under the bar, box or controls")
        #expect(step < 0.12, "\(type.rawValue): a hard line, a \(Int(step * 100))% step between two rows")
    }

    @Test(
        "control: the old `.tabEdge` outside the shell leaves rows sharp under the bar (YO-2) and below the box (JR-1)",
        arguments: [PageType.tabPage, .journalAlone]
    )
    func beforeWasSharp(type: PageType) async throws {
        let (veil, _) = try await read(type, style: .light, before: true)
        #expect(veil > 0.5, "\(type.rawValue): the old edge veiled \(Int((1 - veil) * 100))%, so this test would not catch it")
    }
}
