//
//  GoalsStack.swift
//  V2.goals · the goals tab's stack: GL-1 at the root, GL-2 pushed by a typed route (SCREEN-MAP row 92).
//  Back pops; "turn off" pops and GL-1 reads its list again (row 95). The host says whether the tab
//  bar may show (`onDepthChange`): pushed pages hide it (SCREEN-MAP §5). An entry (JR-4) from GL-2's
//  your-words row is pushed onto the same stack when the host can build one (`entryPage`).
//
import SwiftUI

enum GoalsRoute: Hashable {
    case goal(id: String)
    /// An entry the host builds (JR-4 is the journal group's).
    case entry(id: String)
}

struct GoalsStack: View {
    let model: GoalsModel
    @State private var path: [GoalsRoute]
    /// Goals B (`-DemoGoalMorph B`): the goal that is lifted out of its card into its page, over this stack.
    @State private var morph = GoalMorphModel()
    /// Builds an entry (JR-4) for GL-2's "your words" row; nil while there is nowhere to show one.
    let entryPage: ((String) -> AnyView)?
    /// Which goals have a GL-2 (the host's data knows); the others are plain cards. No by default, so a
    /// caller has to say which goals open (GL-D11).
    let canOpen: (String) -> Bool
    /// Whether a page is pushed (the host hides its tab bar).
    let onDepthChange: (Bool) -> Void

    init(
        model: GoalsModel,
        path: [GoalsRoute] = [],
        entryPage: ((String) -> AnyView)? = nil,
        canOpen: @escaping (String) -> Bool = { _ in false },
        onDepthChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.model = model
        _path = State(initialValue: path)
        self.entryPage = entryPage
        self.canOpen = canOpen
        self.onDepthChange = onDepthChange
    }

    var body: some View {
        NavigationStack(path: $path) {
            GoalsPage(model: model, openGoal: { goal in
                path.append(.goal(id: goal.id))
            }, canOpen: { canOpen($0.id) }, morph: GoalMorphLook.current.isMorph ? morph : nil)
                .rPushedPage()
                // change 14 (F241): the column runs on behind the tab bar into the shell's tab edge, never cut at
                // the stack's foot (UIKit clips a NavigationStack's content there, f194; the journal's fix, f281)
                .shellStackUnclipped()
                .shellMiniPlayerRoom()
                .navigationDestination(for: GoalsRoute.self) { route in
                    Group {
                        switch route {
                        case let .goal(id):
                            GoalDestination(
                                id: id,
                                data: model.data,
                                back: { pop(to: .goal(id: id)) },
                                openEntry: entryPage.map { _ in { path.append(.entry(id: $0)) } },
                                turnedOff: {
                                    pop(to: .goal(id: id))
                                    Task { await model.refresh() }
                                }
                            )
                        case let .entry(id):
                            entryPage?(id)
                        }
                    }
                    .shellMiniPlayerRoom()
                }
        }
        // Goals B: the lifted card is drawn over the whole stack, from its slot to the page and home again
        .overlay {
            if GoalMorphLook.current.isMorph {
                GoalMorphShell(model: morph, data: model.data) {
                    Task { await model.refresh() }
                }
            }
        }
        // F614: with a goal pushed, the page under the Face ID lock is not the goals page alone: it dissolves in whole
        .transformPreference(LockArrivalStagedKey.self) { $0 = $0 && path.isEmpty }
        // a lifted goal is a page over the tab, as a pushed one is (never lifted outside Goals B)
        .onChange(of: path.isEmpty && !morph.isBusy, initial: true) { _, atRoot in
            onDepthChange(!atRoot)
        }
        // F554: a goal pushed over the tab: a swipe goes back, not to the next tab
        .shellReportsPushed(.goals, !path.isEmpty || morph.isBusy)
    }

    /// Back from `route`: removes it and anything pushed above it (a late "gone" never pops another page).
    private func pop(to route: GoalsRoute) {
        if let index = path.lastIndex(of: route) {
            path.removeSubrange(index...)
        }
    }
}

/// GL-2 for one route: keeps its model for as long as the page is pushed.
private struct GoalDestination: View {
    @State private var model: GoalModel
    let back: () -> Void
    let openEntry: ((String) -> Void)?
    let turnedOff: () -> Void

    init(id: String, data: any GoalsData, back: @escaping () -> Void, openEntry: ((String) -> Void)?, turnedOff: @escaping () -> Void) {
        _model = State(initialValue: GoalModel(goalID: id, data: data))
        self.back = back
        self.openEntry = openEntry
        self.turnedOff = turnedOff
    }

    var body: some View {
        GoalPage(model: model, back: back, openEntry: openEntry, turnedOff: turnedOff)
    }
}
