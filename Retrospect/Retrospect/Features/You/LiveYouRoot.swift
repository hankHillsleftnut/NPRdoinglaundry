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
}

/// Identity belongs to the person's data: a switch drops both the model and its navigation path.
private struct LiveYouContent: View {
    let data: LiveYouData
    @State private var model: YouModel
    @State private var navigator = YouNavigator()
    @Environment(\.shellTab) private var shellTab

    init(data: LiveYouData) {
        self.data = data
        _model = State(initialValue: LiveYouRoot.makeModel(data: data))
    }

    var body: some View {
        YouStack(data: data, navigator: navigator, joinsApp: true, opensBeliefs: true) {
            YouPage(model: model, navigator: navigator, loadsOnAppear: false)
        }
        .task(id: shellTab.isShown) {
            guard shellTab.isShown else { return }
            await model.load()
        }
    }
}
