@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// O.bar-row (change 37, F140): the first run's top row, laid out in a real window. The back chevron and
/// the progress bar are on one line; the chevron keeps its 44 hit area with its 32 circle on the margin;
/// the bar fills the rest, leaving the chevron's room mirrored before the other margin (F276); and with no way back the bar is exactly where it was.
@MainActor
@Suite(.serialized)
struct RFlowTopRowTests {
    /// Where the row's parts ended up, in the harness's own space (its origin is the window's safe top-left).
    @MainActor
    final class Probes {
        var back: CGRect?
        var bar: CGRect?
        var width: CGFloat?

        func record(back: CGRect?, bar: CGRect?, width: CGFloat) {
            self.back = back
            self.bar = bar
            self.width = width
        }
    }

    private struct Harness: View {
        let canGoBack: Bool
        let margin: CGFloat
        let probes: Probes

        var body: some View {
            VStack(spacing: RDimension.space0) {
                RFlowTopRow(fraction: 0.4, id: "test", margin: margin, back: canGoBack ? {} : nil)
                Spacer(minLength: RDimension.space0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlayPreferenceValue(RFlowTopRow.PartsKey.self) { parts in
                GeometryReader { proxy in
                    recorded(parts, in: proxy)
                }
            }
        }

        private func recorded(_ parts: [RFlowTopRow.Part: Anchor<CGRect>], in proxy: GeometryProxy) -> Color {
            probes.record(back: parts[.back].map { proxy[$0] }, bar: parts[.bar].map { proxy[$0] }, width: proxy.size.width)
            return Color.clear
        }
    }

    private struct Laid {
        let back: CGRect
        let bar: CGRect
        let width: CGFloat
    }

    /// Hosts the row full screen and waits for its parts.
    private func layOut(canGoBack: Bool, margin: CGFloat = RDimension.spaceScreenMargin) async throws -> Laid {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let probes = Probes()
        window.rootViewController = UIHostingController(rootView: Harness(canGoBack: canGoBack, margin: margin, probes: probes))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0 ..< 100 where probes.back == nil || probes.bar == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(100))
        return try Laid(back: #require(probes.back), bar: #require(probes.bar), width: #require(probes.width))
    }

    @Test("the back chevron and the bar are on one line: same centre, the bar to the right of the chevron")
    func oneLine() async throws {
        let laid = try await layOut(canGoBack: true)
        #expect(abs(laid.back.midY - laid.bar.midY) <= 0.5, "chevron \(laid.back.midY), bar \(laid.bar.midY)")
        #expect(laid.bar.minX >= laid.back.maxX, "the bar starts after the chevron's hit area")
    }

    @Test("the chevron keeps its 44 hit area with its 32 circle on the margin; the checkpoint bar is one circle tall and ends on the other margin")
    func margins() async throws {
        for margin in [RDimension.spaceScreenMargin, RDimension.space5] {
            let laid = try await layOut(canGoBack: true, margin: margin)
            #expect(laid.back.size == CGSize(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget))
            #expect(abs(laid.back.minX + RFlowTopRow.hitOverhang - margin) <= 0.5)
            // F276 (change 4): the chevron's room is mirrored on the right, so the bar ends that far inside the margin
            #expect(abs(laid.bar.maxX - (laid.width - margin - RFlowTopRow.chevronRoom)) <= 0.5)
            // changes 45/46: the hairline is now the checkpoint bar, as tall as a full checkpoint circle (its line stays
            // sizeProgress thick)
            #expect(abs(laid.bar.height - RCheckpointBar.big * 2) <= 0.01)
            // the circle's edge to the bar is one small step of the space scale
            #expect(abs(laid.bar.minX - (laid.back.maxX - RFlowTopRow.hitOverhang) - RDimension.space3) <= 0.5)
        }
    }

    @Test("with no way back the chevron keeps its space: the bar does not move or change length")
    func barNeverJumps() async throws {
        let with = try await layOut(canGoBack: true)
        let without = try await layOut(canGoBack: false)
        #expect(with.bar == without.bar)
        #expect(with.back == without.back)
        #expect(with.bar.minX >= with.back.maxX)
    }

    @Test("the bar sits centred on the page, with the chevron and without it (F276)")
    func barCentred() async throws {
        for canGoBack in [true, false] {
            let laid = try await layOut(canGoBack: canGoBack)
            #expect(abs(laid.bar.midX - laid.width / 2) <= 0.5, "bar centre \(laid.bar.midX), page centre \(laid.width / 2)")
            #expect(abs(laid.bar.minX - (laid.width - laid.bar.maxX)) <= 0.5)
        }
    }

    @Test("the row is one navigation bar tall, at the top of the page")
    func height() async throws {
        let laid = try await layOut(canGoBack: true)
        #expect(abs(laid.back.minY) <= 0.5)
        #expect(abs(laid.back.maxY - RDimension.sizeNavBar) <= 0.5)
    }
}
