//
//  YouStack.swift
//  V2.you: the You tab's pushes as typed routes (ios-navigation-and-flows): YO-3 a source and YO-5 what
//  i know about you push over the tab page; back pops. Another group's screen (a goal, settings) is not
//  pushed from here: the registry holds those groups' launchers (each with its own stack and tab bar), not
//  pushable pages, so those controls aren't buttons until the wiring PR connects the groups (YO-D14).
//  The system bar is hidden: every page draws its own RTopBar; the edge swipe still goes back.
//  DEMO.app.b: another group's page comes through the app route table (G0): `.app(route)` is built by its
//  owning group and pushed here, and pages under the stack's root push one with the environment's router.
//
import SwiftUI

enum YouRoute: Hashable {
    /// YO-5.
    case whatIKnow
    /// YO-3, by source id.
    case source(String)
    /// Another group's page (ST-1 from your picture), built by its owner (AppRoutes).
    case app(AppRoute)
}

@MainActor
@Observable
final class YouNavigator {
    var path: [YouRoute]
    /// A belief picked on a pushed page (YO-5); the tab page opens it in its sheet and clears this.
    var pendingNode: Flows.NodeRef?

    /// Back to the tab page, which opens `ref` in `NodeSheet`.
    func openBelief(_ ref: Flows.NodeRef) {
        pendingNode = ref
        path = []
    }

    init(path: [YouRoute] = []) {
        self.path = path
    }

    func push(_ route: YouRoute) {
        path.append(route)
    }

    func pop() {
        _ = path.popLast()
    }

    /// Back from `route`: removes it and anything pushed above it (a late back never pops another page).
    func pop(to route: YouRoute) {
        if let index = path.lastIndex(of: route) {
            path.removeSubrange(index...)
        }
    }

    /// What a "this supports" row opens: YO-5 for an answer; a goal (GL-2, another group) nothing yet.
    func opener(for supported: Flows.Supported) -> (() -> Void)? {
        switch supported.kind {
        case .knowledge:
            return { [weak self] in self?.push(.whatIKnow) }
        case .goal:
            return nil
        }
    }
}

struct YouStack<Root: View>: View {
    let data: any YouData
    @Bindable var navigator: YouNavigator
    /// Pages under the root may push another group's page (`.app`): only where the host gives those
    /// pages their data (the demo). Off: your picture and the rest stay inert, as drawn (YO-D14).
    var joinsApp = false
    /// Rows that carry a real belief open it in the tab page's sheet (live); off, they stay as drawn.
    var opensBeliefs = false
    @ViewBuilder let root: () -> Root

    @Environment(\.appRouter) private var router

    var body: some View {
        NavigationStack(path: $navigator.path) {
            root()
                .rPushedPage()
                // F554: shadows fall past the stack's edges, never cut square (the journal's f281, the goals' change 14)
                .shellStackUnclipped()
                .shellMiniPlayerRoom()
                .navigationDestination(for: YouRoute.self) { route in
                    YouDestination(route: route, data: data, navigator: navigator, opensBeliefs: opensBeliefs)
                        .rPushedPage()
                        .shellStackUnclipped()
                        .shellMiniPlayerRoom()
                }
        }
        // F554: "what I know" (or any page) pushed over you: a swipe right goes back to you, not to goals
        .shellReportsPushed(.you, !navigator.path.isEmpty)
        // F614: with a page pushed, the page under the Face ID lock is not the You page alone: it dissolves in whole
        .transformPreference(LockArrivalStagedKey.self) { $0 = $0 && navigator.path.isEmpty }
        // another group's page lands on this stack, so its back returns here (only where the host joins it)
        .transformEnvironment(\.appRouter) { router in
            router.push = joinsApp ? { navigator.push(.app($0)) } : nil
        }
        .environment(\.youAppPresent, router.present)
    }
}

extension EnvironmentValues {
    /// The shell's sheet presenter, kept for the app pages this stack pushes.
    @Entry var youAppPresent: ((AppSheet) -> Void)?
}

/// One pushed page; each owns its model for as long as it is on the stack.
private struct YouDestination: View {
    let route: YouRoute
    let data: any YouData
    let navigator: YouNavigator
    var opensBeliefs = false

    var body: some View {
        switch route {
        case .whatIKnow:
            WhatIKnowDestination(data: data, back: navigator.pop, open: opensBeliefs ? { navigator.openBelief($0) } : nil)
        case let .source(id):
            YouSourceScreen(sourceID: id, data: data, navigator: navigator)
        case let .app(route):
            YouAppDestination(route: route, navigator: navigator)
        }
    }
}

/// Another group's page on the You stack: back pops it, and it pushes further pages onto this stack.
private struct YouAppDestination: View {
    let route: AppRoute
    let navigator: YouNavigator
    @Environment(\.youAppPresent) private var present

    var body: some View {
        AppRoutes.page(for: route, in: AppRouteContext(
            back: { navigator.pop(to: .app(route)) },
            open: { navigator.push(.app($0)) },
            present: present
        ))
    }
}

private struct WhatIKnowDestination: View {
    @State private var model: WhatIKnowModel
    let back: () -> Void
    let open: ((Flows.NodeRef) -> Void)?

    init(data: any YouData, back: @escaping () -> Void, open: ((Flows.NodeRef) -> Void)?) {
        _model = State(initialValue: WhatIKnowModel(data: data))
        self.back = back
        self.open = open
    }

    var body: some View {
        WhatIKnowPage(model: model, back: back, open: open)
    }
}

/// YO-3 with its own model, pushed or (in the launcher) at the stack's root.
struct YouSourceScreen: View {
    @State private var model: YouSourceModel
    let navigator: YouNavigator

    init(sourceID: String, data: any YouData, navigator: YouNavigator) {
        _model = State(initialValue: YouSourceModel(sourceID: sourceID, data: data))
        self.navigator = navigator
    }

    var body: some View {
        YouSourcePage(model: model, back: navigator.pop, open: navigator.opener(for:))
    }
}
