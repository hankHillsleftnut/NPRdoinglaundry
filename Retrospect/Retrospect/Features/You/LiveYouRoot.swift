// YO.mount (Q-G, 2 Nov): the person's You tab inside the live shell.
import SwiftUI

struct LiveYouRoot: View {
    @Environment(Platform.AppEnvironment.self) private var platform

    var body: some View {
        if let you = platform.person?.youData {
            LiveYouContent(data: you)
                .id(ObjectIdentifier(you))
        } else {
            RColor.backgroundCanvas
        }
    }

    static func makeModel(data: any YouData) -> YouModel {
        YouModel(data: data)
    }

    /// What the server gave is on the page; anything else (offline, a failure) is looked for again at the next show.
    static func settled(_ state: Flows.YouState<Flows.YouAtRest>, from data: LiveYouData) -> Bool {
        !data.wentUnanswered && settled(state)
    }

    static func settled(_ state: Flows.YouState<Flows.YouAtRest>) -> Bool {
        if case .content = state {
            return true
        }
        return false
    }
}

/// Identity belongs to the person's data: a switch drops both the model and its navigation path.
private struct LiveYouContent: View {
    let data: LiveYouData
    @State private var model: YouModel
    @State private var navigator = YouNavigator()
    @Environment(\.shellTab) private var shellTab
    /// PW.everyone: where "show the plans" is said.
    @Environment(\.planGate) private var planGate
    /// A7: coming back to the tab reads again at most once a minute.
    @State private var looks = LookThrottle()

    init(data: LiveYouData) {
        self.data = data
        _model = State(initialValue: LiveYouRoot.makeModel(data: data))
    }

    var body: some View {
        YouStack(data: data, navigator: navigator, joinsApp: true, opensBeliefs: true) {
            YouPage(model: model, navigator: navigator, loadsOnAppear: false)
        }
        // PW.everyone: a question the person just asked needs a plan, so the plans rise over the page (their question
        // stays in the field); once a plan is confirmed it is asked again as typed
        .onChange(of: model.needsPlan) { _, needs in
            if needs {
                planGate?.raise(.asking)
            }
        }
        .onChange(of: planGate?.unlocks) {
            Task { await model.askAgainAfterPlan() }
        }
        .task(id: shellTab.isShown) {
            guard shellTab.isShown, looks.begin(for: data) else { return }
            await model.load()
            if !LiveYouRoot.settled(model.restState, from: data) || Task.isCancelled {
                looks.forget()
            }
        }
    }
}
