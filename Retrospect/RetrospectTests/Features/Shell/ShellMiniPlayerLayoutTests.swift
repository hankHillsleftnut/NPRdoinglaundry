@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// JR.mini-overlap: the real shell around the real journal page, in the stack the app mounts it in, laid
/// out in a real window. The composer's text view is the live UIKit view, so its frame and hit test are
/// what a finger gets. A NavigationStack drops the safe area the shell adds, which let the mini-player
/// sit on the composer. (The real keyboard is checked on the simulator: a test window gets no keyboard
/// avoidance from a posted notification, only the shell's own response to it.)
@MainActor
@Suite(.serialized)
struct ShellMiniPlayerLayoutTests {
    /// The screen under test. `small` is an iPhone SE: 375 x 667, no home indicator, compact height.
    enum Screen: CaseIterable {
        case full
        case small
    }

    /// The journal's own brief, as a card or as its mini-player under the top bar.
    enum Brief: CaseIterable {
        case card
        case mini
    }

    @MainActor
    final class Probes {
        var mini: CGRect?
        var deleteRow: CGRect?
    }

    private actor Shapes: Flows.BriefShapeStore {
        private var saved = Flows.BriefShapeRecord.fresh(briefID: SampleJournalContent.brief.id, at: Date())
            .applying(.started, at: Date())
            .applying(.progressed(seconds: 40, duration: 126), at: Date())

        func record(for briefID: String) -> Flows.BriefShapeRecord? {
            saved.briefID == briefID ? saved : nil
        }

        func note(_: Flows.BriefShapeRecord.Event, briefID _: String) {}
    }

    private struct Harness: View {
        let stacked: Bool
        let showsMini: Bool
        let screen: Screen
        let brief: Brief
        let probes: Probes
        /// Opens JR-4 on a sample entry over the journal, with delete on.
        var opensEntry = false
        var miniOffset: CGFloat = 0
        @State private var entries = SampleEntriesData(scenario: .rest)
        @State private var model = ShellModel(selection: .journal, available: [.journal])
        @State private var data = SampleJournalData(scenario: .full)
        @State private var shapes = Shapes()
        @State private var path: [String] = []
        @State private var opened = false
        @State private var isOpen = false

        var body: some View {
            ShellPage(model: model, miniPlayer: showsMini ? AnyView(mini) : nil) { tab, _ in
                tab == .journal ? AnyView(page) : nil
            }
            .environment(\.rCompactHeight, screen == .small)
            .environment(\.destructiveRowFrame) { probes.deleteRow = $0 }
            .onAppear {
                guard !opened else { return }
                opened = true
                path = opening
            }
        }

        private var mini: some View {
            RMiniPlayer(
                title: "the week you stopped rushing", subline: "8 min left", artwork: RArtworkRecipes.weekly,
                phase: .paused, progress: 0.3, open: {}, well: {}
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { probes.mini = $0 }
            .offset(y: miniOffset)
        }

        private var journal: some View {
            JournalPageContainer(today: SampleJournalContent.today)
                .environment(\.journalData, data)
                .environment(\.briefShapes, brief == .mini ? shapes : nil)
        }

        @ViewBuilder private var page: some View {
            if stacked {
                JournalDrawerStack(path: $path, isOpen: $isOpen) { _ in
                    Color.clear
                } journal: {
                    journal
                } entry: { id in
                    if opensEntry {
                        EntryScreen(id: id, data: entries, capabilities: EntryCapabilities(delete: true), back: {})
                    }
                }
            } else {
                journal
            }
        }

        fileprivate var opening: [String] {
            opensEntry ? [SampleEntries.hereID] : []
        }
    }

    private struct Laid {
        let window: UIWindow
        let probes: Probes
        let field: UIView

        var fieldFrame: CGRect {
            field.convert(field.bounds, to: window)
        }

        /// The composer's whole pill: 56 tall around its field, the corner button (send, mic) inside it.
        var pillBottom: CGFloat {
            fieldFrame.midY + RDimension.sizeRowDefault / 2
        }

        var pillTop: CGFloat {
            fieldFrame.midY - RDimension.sizeRowDefault / 2
        }

        /// The thread: the page's tallest scroll view (a text view is one too), as far as its rows rest: the
        /// view runs on behind the box and the tabs (F258), its bottom content inset keeps the last row above them.
        var thread: CGRect? {
            func scrolls(in view: UIView) -> [UIScrollView] {
                let own = (view as? UIScrollView).flatMap { $0 is UITextView ? nil : $0 }
                return (own.map { [$0] } ?? []) + view.subviews.flatMap(scrolls)
            }
            return scrolls(in: window).map { scroll in
                var frame = scroll.convert(scroll.bounds, to: window)
                frame.size.height -= scroll.adjustedContentInset.bottom
                return frame
            }.max { $0.height < $1.height }
        }
    }

    private func composerField(in view: UIView) -> UIView? {
        if view is UITextView || view is UITextField {
            return view
        }
        return view.subviews.lazy.compactMap { composerField(in: $0) }.first
    }

    private func layOut(
        stacked: Bool = true, showsMini: Bool = true, screen: Screen = .full, brief: Brief = .card
    ) async throws -> Laid {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        if screen == .small {
            window.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        }
        let probes = Probes()
        let harness = Harness(stacked: stacked, showsMini: showsMini, screen: screen, brief: brief, probes: probes)
        window.rootViewController = UIHostingController(rootView: harness)
        window.makeKeyAndVisible()
        for _ in 0 ..< 200 where (showsMini && probes.mini == nil) || composerField(in: window) == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        // the mini-player's height comes back through the shell's state: let the layout settle
        try await Task.sleep(for: .milliseconds(600))
        return try Laid(window: window, probes: probes, field: #require(composerField(in: window)))
    }

    private func layOutEntry(screen: Screen, miniOffset: CGFloat = 0) async throws -> (window: UIWindow, probes: Probes) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        if screen == .small {
            window.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        }
        let probes = Probes()
        let harness = Harness(
            stacked: true, showsMini: true, screen: screen, brief: .card, probes: probes,
            opensEntry: true, miniOffset: miniOffset
        )
        window.rootViewController = UIHostingController(rootView: harness)
        window.makeKeyAndVisible()
        for _ in 0 ..< 200 where probes.mini == nil || probes.deleteRow == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        // the entry loads, the page pushes, and the mini-player's height comes back through the shell's state
        try await Task.sleep(for: .milliseconds(1500))
        return (window, probes)
    }

    private func clearsMiniPlayer(_ row: CGRect, mini: CGRect) -> Bool {
        row.maxY <= mini.minY && !row.intersects(mini)
    }

    @Test("with an episode loaded, an entry's whole delete row sits above the mini-player", arguments: Screen.allCases)
    func deleteRowClearsTheMiniPlayer(_ screen: Screen) async throws {
        let laid = try await layOutEntry(screen: screen)
        defer { laid.window.isHidden = true }
        let mini = try #require(laid.probes.mini)
        let row = try #require(laid.probes.deleteRow, "the entry's delete row did not lay out")
        #expect(row.height >= RDimension.sizeTouchTarget)
        #expect(laid.window.bounds.contains(row), "part of the delete row is off screen")
        #expect(clearsMiniPlayer(row, mini: mini), "the mini-player covers part of the delete row: \(row), mini-player: \(mini)")
    }

    @Test("the full-row check rejects a mini-player covering only the lower half of the delete row", arguments: Screen.allCases)
    func partialOverlapIsRejected(_ screen: Screen) async throws {
        let baseline = try await layOutEntry(screen: screen)
        defer { baseline.window.isHidden = true }
        let baselineMini = try #require(baseline.probes.mini)
        let baselineRow = try #require(baseline.probes.deleteRow)
        baseline.window.isHidden = true

        // Moving only the test harness's mini-player leaves the real row's layout and action unchanged.
        let covered = try await layOutEntry(screen: screen, miniOffset: baselineRow.midY - baselineMini.minY)
        defer { covered.window.isHidden = true }
        let mini = try #require(covered.probes.mini)
        let row = try #require(covered.probes.deleteRow)
        #expect(abs(row.minY - baselineRow.minY) < 1)
        #expect(abs(row.height - baselineRow.height) < 1, "the probe must retain the row's covered portion")
        #expect(row.minY < mini.minY, "the row must remain partly uncovered")
        #expect(row.maxY > mini.minY, "the mini-player must cover the row's lower half")
        #expect(row.intersects(mini))
        #expect(!clearsMiniPlayer(row, mini: mini), "the same check must reject partial overlap")
    }

    @Test(
        "F308: with an episode loaded the mini-player rests above the whole composer, which stays at the bar and takes the finger",
        arguments: Screen.allCases, Brief.allCases
    )
    func composerClearsTheMiniPlayer(_ screen: Screen, _ brief: Brief) async throws {
        let laid = try await layOut(screen: screen, brief: brief)
        defer { laid.window.isHidden = true }
        let mini = try #require(laid.probes.mini)
        let field = laid.fieldFrame
        #expect(field.minY >= laid.window.safeAreaInsets.top)
        // the order is mini-player, then the box, then the tabs (founder, 16 Nov: "mini player on top not bottom")
        #expect(mini.maxY <= laid.pillTop, "the mini-player isn't above the box: \(mini), box top \(laid.pillTop)")
        #expect(mini.minY >= laid.window.safeAreaInsets.top)
        let hit = laid.window.hitTest(CGPoint(x: field.midX, y: field.midY), with: nil)
        #expect(hit?.isDescendant(of: laid.field) == true, "the composer's field doesn't take the tap")
    }

    @Test("the thread's rows rest above the composer, so its last rows aren't hidden (it runs on behind it, F258)", arguments: Screen.allCases, Brief.allCases)
    func threadEndsAboveTheComposer(_ screen: Screen, _ brief: Brief) async throws {
        let laid = try await layOut(screen: screen, brief: brief)
        defer { laid.window.isHidden = true }
        let thread = try #require(laid.thread)
        #expect(thread.height >= RDimension.sizeRowDefault)
        #expect(thread.maxY <= laid.fieldFrame.minY)
        // F308: and above the mini-player resting on the box
        let mini = try #require(laid.probes.mini)
        #expect(thread.maxY <= mini.minY + 1)
    }

    @Test("the stack gives the journal the same room as a page without one: nothing is padded twice", arguments: Screen.allCases)
    func stackMatchesAPlainPage(_ screen: Screen) async throws {
        let plain = try await layOut(stacked: false, screen: screen)
        let plainField = plain.fieldFrame
        plain.window.isHidden = true
        let stacked = try await layOut(screen: screen)
        defer { stacked.window.isHidden = true }
        #expect(abs(stacked.fieldFrame.maxY - plainField.maxY) < 1)
    }

    @Test("F308: the mini-player takes no room from the box: it stays at the bar, loaded or not", arguments: Screen.allCases)
    func theBoxStaysAtTheBar(_ screen: Screen) async throws {
        let without = try await layOut(showsMini: false, screen: screen)
        let resting = without.fieldFrame
        without.window.isHidden = true
        let with = try await layOut(screen: screen)
        defer { with.window.isHidden = true }
        #expect(abs(with.fieldFrame.maxY - resting.maxY) < 1)
    }

    @Test("with nothing loaded the composer stays where it was", arguments: Screen.allCases)
    func noMiniPlayerNoRoom(_ screen: Screen) async throws {
        let plain = try await layOut(stacked: false, showsMini: false, screen: screen)
        let plainField = plain.fieldFrame
        plain.window.isHidden = true
        let stacked = try await layOut(showsMini: false, screen: screen)
        defer { stacked.window.isHidden = true }
        #expect(abs(stacked.fieldFrame.maxY - plainField.maxY) < 1)
    }

    @Test("the keyboard takes the mini-player's room back, and it returns when the keyboard goes")
    func keyboardTakesTheRoom() async throws {
        let laid = try await layOut()
        defer { laid.window.isHidden = true }
        let resting = laid.fieldFrame
        let mini = try #require(laid.probes.mini)

        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        try await Task.sleep(for: .milliseconds(800))
        #expect(laid.fieldFrame.minY >= mini.maxY, "the composer moved into the room of a mini-player that stepped aside")

        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        try await Task.sleep(for: .milliseconds(800))
        #expect(abs(laid.fieldFrame.maxY - resting.maxY) < 1)
    }
}
