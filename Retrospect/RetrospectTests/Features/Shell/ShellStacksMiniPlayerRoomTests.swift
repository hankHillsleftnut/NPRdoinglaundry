@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// JR.mini-overlap follow-up: every tab's NavigationStack keeps its pages clear of the shell's mini-player.
/// A stack drops the safe area the shell adds, so the stacks apply `.shellMiniPlayerRoom()` on the root and
/// on each destination.
@MainActor
@Suite(.serialized)
struct ShellStacksMiniPlayerRoomTests {
    @MainActor
    final class Probes {
        var bottomWith: CGFloat?
        var bottomWithout: CGFloat?
    }

    private struct Harness: View {
        let probes: Probes
        @State private var model = ShellModel(selection: .journal, available: [.journal])

        var body: some View {
            ShellPage(model: model, miniPlayer: AnyView(mini)) { _, _ in
                AnyView(
                    NavigationStack {
                        VStack(spacing: RDimension.space0) {
                            Color.clear
                                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { probes.bottomWith = $0 }
                                .shellMiniPlayerRoom()
                            Color.clear
                                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { probes.bottomWithout = $0 }
                        }
                    }
                )
            }
        }

        private var mini: some View {
            RMiniPlayer(
                title: "the week you stopped rushing", subline: "8 min left", artwork: RArtworkRecipes.weekly,
                phase: .paused, progress: 0.3, open: {}, well: {}
            )
        }
    }

    @Test("inside a stack in the shell, the room modifier adds bottom safe area that the stack dropped")
    func roomIsAddedInsideTheStack() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let probes = Probes()
        window.rootViewController = UIHostingController(rootView: Harness(probes: probes))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0 ..< 200 where probes.bottomWith == nil || probes.bottomWithout == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(600))
        let with = try #require(probes.bottomWith)
        let without = try #require(probes.bottomWithout)
        #expect(with > without, "the room modifier adds the mini-player's room to the page")
    }

    @Test("the goals, you and app-route stacks each apply the room on the root and on the destinations")
    func stacksApplyTheRoom() throws {
        let files = ReleaseRouteTableTests.swiftFiles(in: ReleaseRouteTableTests.appRoot)
        for path in ["Features/Goals/GoalsStack.swift", "Features/You/YouStack.swift", "Features/Shell/Routes/AppRoutes.swift"] {
            let file = try #require(files.first { $0.path == path })
            let code = ReleaseRouteTableTests.stripped(file.text)
            #expect(code.components(separatedBy: ".shellMiniPlayerRoom()").count - 1 >= 2, "\(path) must apply the room on root and destination")
        }
    }
}
