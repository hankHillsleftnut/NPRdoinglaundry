@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// V2 lane 0 · the tab bar: four places in Paper's order, lowercase labels, a real SF Symbol for each,
/// and Paper's slot numbers in the tokens (c:tab-bar/item B4A-0: 72 × 48, icon 22). Tokens are additive.
@MainActor
struct RTabBarTests {
    @Test("the journal's title draws small while writing (F541), in a bar of the same height, which the large title sets")
    func journalTitle() throws {
        for scheme in [ColorScheme.light, .dark] {
            func render(collapsed: Bool) throws -> UIImage {
                let bar = RTopBar(variant: .journal(title: "journal", collapsed: collapsed, openDrawer: nil))
                let renderer = ImageRenderer(content: bar.frame(width: 402).environment(\.colorScheme, scheme))
                return try #require(renderer.uiImage)
            }
            let resting = try render(collapsed: false)
            let writing = try render(collapsed: true)
            #expect(resting.pngData() != writing.pngData())
            #expect(resting.size == writing.size, "the bar never changes height: the title moves by a transform")
            #expect(writing.size.height >= RTextStyle.inkTitle.scaledSize(at: .large))
        }
    }

    /// The middle of what is drawn right of `from` (points), from the picture's alpha; nil when nothing is.
    private func drawnCentre(of image: CGImage, scale: CGFloat, from: CGFloat) -> CGFloat? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let first = Int((from * scale).rounded())
        let inked = (first ..< width).filter { column in
            (0 ..< height).contains { row in pixels[(row * width + column) * 4 + 3] > 127 }
        }
        guard let low = inked.first, let high = inked.last else { return nil }
        return CGFloat(low + high + 1) / 2 / scale
    }

    @Test("small, the journal's word sits on the bar's centre in the first pass drawn, never at the leading edge")
    func journalTitleCentred() throws {
        func centre(collapsed: Bool) throws -> CGFloat {
            let bar = RTopBar(variant: .journal(title: "journal", collapsed: collapsed, openDrawer: nil))
            let renderer = ImageRenderer(content: bar.frame(width: 402).environment(\.colorScheme, .light))
            renderer.scale = 3
            let image = try #require(renderer.cgImage)
            // past the drawer button's slot (16 + 44), so only the word is read
            return try #require(drawnCentre(of: image, scale: 3, from: RDimension.space4 + RDimension.sizeTouchTarget))
        }
        let small = try centre(collapsed: true)
        let large = try centre(collapsed: false)
        #expect(abs(small - 201) < 3, "one pass, no measurement behind it: already centred")
        #expect(large < 150, "at rest it stays at the leading edge, after the button")
    }

    @Test("four tabs, in Paper's order, lowercase")
    func order() {
        #expect(RTab.allCases.map(\.title) == ["journal", "podcasts", "goals", "you"])
        for tab in RTab.allCases {
            #expect(tab.title == tab.title.lowercased())
        }
    }

    @Test("every tab's symbol exists on this iOS")
    func symbolsExist() {
        for tab in RTab.allCases {
            #expect(UIImage(systemName: tab.symbol) != nil, "no SF Symbol \(tab.symbol)")
        }
        #expect(Set(RTab.allCases.map(\.symbol)).count == RTab.allCases.count)
    }

    @Test("Paper's slot numbers, and the existing tab tokens unchanged")
    func tokens() {
        #expect(RDimension.sizeTabItemWidth == 72)
        #expect(RDimension.sizeTabItemHeight == 48)
        #expect(RDimension.sizeTabItemMinWidth == 64)
        #expect(RDimension.sizeTabIcon == 22)
        #expect(RIconSize.tab.points == 22)
        // additive only: what was there before stays
        #expect(RDimension.sizeTabBar == 49)
        #expect(RIconSize.regular.points == RDimension.sizeIconDefault)
        // four slots and three gaps fit an iPhone SE's width with the screen margins to spare
        let row = 4 * RDimension.sizeTabItemWidth + 3 * RDimension.space3
        #expect(row <= 375 - 2 * RDimension.spaceScreenMargin)
    }
}
