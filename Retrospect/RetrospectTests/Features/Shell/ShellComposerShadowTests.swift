//
//  ShellComposerShadowTests.swift
//  f281 (F267, F83 change 7): the journal box's shadow must fall softly past the tab bar's top, never cut by a
//  hard line. Two things cut it on build 0ca42446: UIKit's navigation views clipping the journal's stack at the
//  bar's top (f194), and F259's page feet drawn OVER the pages as a flat band. This renders the composer foot as
//  the shell lays it out (a NavigationStack ending at the bar's top, the box resting 16 above it, the feet in
//  the bar's room beneath) in a real window, and reads the pixel column under the box across that line.
//
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

@MainActor
struct ShellComposerShadowTests {
    static let size = CGSize(width: 402, height: 500)
    static let barRoom: CGFloat = 100
    static let box: CGFloat = 56

    /// The shell's composer foot: the journal's stack, then the bar's room, the feet under both (ShellPage).
    private struct Foot: View {
        var body: some View {
            VStack(spacing: RDimension.space0) {
                NavigationStack {
                    VStack(spacing: RDimension.space0) {
                        Spacer()
                        Color.clear
                            .frame(height: ShellComposerShadowTests.box)
                            .rRaised(RDimension.radiusComposer)
                            .padding(.horizontal, RDimension.spaceScreenMargin)
                            .padding(.bottom, JournalPage.composerBottomPadding)
                    }
                    .background(RColor.backgroundCanvas)
                    .shellStackUnclipped()
                    .toolbar(.hidden, for: .navigationBar)
                }
                Color.clear.frame(height: ShellComposerShadowTests.barRoom)
            }
            .background(alignment: .bottom) {
                ShellDrawerFootLayer(
                    foot: ShellDrawerFoot(offset: 0, travel: 328, depth: 1, corner: 0),
                    screenWidth: ShellComposerShadowTests.size.width
                )
                .frame(height: ShellComposerShadowTests.barRoom)
            }
            .background(RColor.backgroundCanvas)
            .ignoresSafeArea()
        }
    }

    private func column(style: UIUserInterfaceStyle) async throws -> [Double] {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: Self.size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: Foot())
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
        // the column under the box's middle
        let x = cg.width / 2
        context.draw(cg, in: CGRect(x: -x, y: 0, width: cg.width, height: height))
        return (0 ..< height).map { row -> Double in
            let index = row * 4
            return 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])
        }
    }

    @Test("light and dark: the shadow under the box falls off smoothly across the tab bar's top, with no step", arguments: [UIUserInterfaceStyle.light, .dark])
    func shadowCrossesTheBarTop(style: UIUserInterfaceStyle) async throws {
        let luma = try await column(style: style)
        let barTop = Int(Self.size.height - Self.barRoom)
        let boxFoot = barTop - Int(JournalPage.composerBottomPadding)
        // the canvas, far below the shadow's reach
        let canvas = luma[luma.count - 4]
        // from just under the box to deep in the bar's room, rows change gradually
        let start = boxFoot + 3
        let steps = (start ..< barTop + 40).map { abs(luma[$0 + 1] - luma[$0]) }
        let largest = steps.max() ?? 0
        #expect(largest < 3, "no hard line: the largest step between rows is \(largest)")
        // the shadow is there, both above and below the line, and lightens toward the canvas
        #expect(luma[barTop - 2] < canvas - 1, "shadow under the box (\(luma[barTop - 2]) vs canvas \(canvas))")
        #expect(luma[barTop + 2] < canvas - 1, "the shadow carries on past the bar's top (\(luma[barTop + 2]) vs canvas \(canvas))")
        #expect(luma[barTop + 30] >= luma[barTop + 2] - 0.5, "it fades toward the canvas, never darkens again")
    }
}
