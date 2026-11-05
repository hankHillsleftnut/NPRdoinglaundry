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

        /// The thread: the page's tallest scroll view (a text view is one too).
        var thread: CGRect? {
            func scrolls(in view: UIView) -> [UIScrollView] {
                let own = (view as? UIScrollView).flatMap { $0 is UITextView ? nil : $0 }
                return (own.map { [$0] } ?? []) + view.subviews.flatMap(scrolls)
            }
            return scrolls(in: window).map { $0.convert($0.bounds, to: window) }.max { $0.height < $1.height }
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

    /// The accessibility frame (screen points) of the element with `identifier`, found through the live hierarchy.
    private func frame(ofIdentifier identifier: String, in object: NSObject) -> CGRect? {
        if object.accessibilityIdentifier == identifier {
            return object.accessibilityFrame
        }
        var children: [NSObject] = []
        if let view = object as? UIView {
            children += view.subviews
            children += (view.accessibilityElements ?? []).compactMap { $0 as? NSObject }
            let count = view.accessibilityElementCount()
            if count != NSNotFound {
                children += (0 ..< count).compactMap { view.accessibilityElement(at: $0) as? NSObject }
            }
        } else if let container = object as? UIAccessibilityContainer {
            let count = container.accessibilityElementCount()
            if count != NSNotFound {
                children += (0 ..< count).compactMap { container.accessibilityElement?(at: $0) as? NSObject }
            }
        }
        return children.lazy.compactMap { frame(ofIdentifier: identifier, in: $0) }.first
    }

    @Test("with an episode loaded, an entry's delete row sits above the mini-player and takes the tap", arguments: Screen.allCases)
    func deleteRowClearsTheMiniPlayer(_ screen: Screen) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        if screen == .small {
            window.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        }
        defer { window.isHidden = true }
        let probes = Probes()
        let harness = Harness(stacked: true, showsMini: true, screen: screen, brief: .card, probes: probes, opensEntry: true)
        window.rootViewController = UIHostingController(rootView: harness)
        window.makeKeyAndVisible()
        var row: CGRect?
        for _ in 0 ..< 250 where row == nil || probes.mini == nil {
            try await Task.sleep(for: .milliseconds(20))
            row = frame(ofIdentifier: "entry.delete", in: window)
        }
        try await Task.sleep(for: .milliseconds(600))
        let delete = try #require(frame(ofIdentifier: "entry.delete", in: window), "the delete row is on the page")
        let mini = try #require(probes.mini)
        #expect(delete.maxY <= mini.minY, "the mini-player covers the delete row")
        #expect(!delete.intersects(mini))
        #expect(window.bounds.contains(CGPoint(x: delete.midX, y: delete.midY)))
        #expect(!mini.contains(CGPoint(x: delete.midX, y: delete.midY)), "the mini-player would take the tap")
    }

    @Test(
        "with an episode loaded the whole composer sits above the mini-player and takes the finger",
        arguments: Screen.allCases, Brief.allCases
    )
    func composerClearsTheMiniPlayer(_ screen: Screen, _ brief: Brief) async throws {
        let laid = try await layOut(screen: screen, brief: brief)
        defer { laid.window.isHidden = true }
        let mini = try #require(laid.probes.mini)
        let field = laid.fieldFrame
        #expect(field.minY >= laid.window.safeAreaInsets.top)
        #expect(laid.pillBottom <= mini.minY)
        let hit = laid.window.hitTest(CGPoint(x: field.midX, y: field.midY), with: nil)
        #expect(hit?.isDescendant(of: laid.field) == true, "the composer's field doesn't take the tap")
    }

    @Test("the thread ends above the composer, so its last rows aren't hidden", arguments: Screen.allCases, Brief.allCases)
    func threadEndsAboveTheComposer(_ screen: Screen, _ brief: Brief) async throws {
        let laid = try await layOut(screen: screen, brief: brief)
        defer { laid.window.isHidden = true }
        let thread = try #require(laid.thread)
        #expect(thread.height >= RDimension.sizeRowDefault)
        #expect(thread.maxY <= laid.fieldFrame.minY)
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
        #expect(laid.fieldFrame.minY >= mini.minY, "the composer kept the room of a mini-player that stepped aside")

        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        try await Task.sleep(for: .milliseconds(800))
        #expect(abs(laid.fieldFrame.maxY - resting.maxY) < 1)
    }
}
