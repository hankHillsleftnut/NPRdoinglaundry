//
//  YouScreens+Launcher.swift
//  V2 lane 3 (plan-v2.md §3): YO-1 you, YO-2 search, YO-3 a source, YO-4 a node, YO-5 what i know
//  about you, opened with `-Screen YO-<n> -State <state> -Data sample`. Dark: listed here and
//  nowhere in the release root.
//
//  States: YO-1 `rest`; YO-2 `found`, `cited` (a real-shaped answer: change 21), `nothing` (c:answer/abstained
//  K24-0); YO-3 `rest` (no edit from You, founder 27 Oct), `document` (a named document: change 22), `markdown` and
//  `long` (a document read as headings and text: change 23);
//  YO-4 `person` (the map with a node's sheet up); YO-5 `rest`. The tab page sits under a static tab bar
//  (the shell joins in a wiring PR, integrator 26 Oct). Pages that aren't built yet below a pushed one
//  open at their stack's root, so back has nowhere to go there (as the account page's launcher).
//  Another group's screens (a goal, settings) are not opened from here until the wiring PR (YO-D14).
//
#if DEBUG
import SwiftUI

enum YouScreens: ScreenGroup {
    static let name = "you"
    static let screens: [LaunchableScreen] = [
        LaunchableScreen(id: "YO-1", states: ["rest"]) { _ in
            AnyView(YouTabLaunch(asking: nil, opensNode: false))
        },
        LaunchableScreen(id: "YO-4", states: ["person"]) { _ in
            AnyView(YouTabLaunch(asking: nil, opensNode: true))
        },
        LaunchableScreen(id: "YO-2", states: YouSearchState.allCases.map(\.rawValue)) { arguments in
            AnyView(YouTabLaunch(asking: YouSearchState(rawValue: arguments.state) ?? .found, opensNode: false))
        },
        LaunchableScreen(id: "YO-5", states: ["rest", "offline", "failed"]) { arguments in
            AnyView(WhatIKnowLaunch(scenario: arguments.state == "offline" ? .offline : (arguments.state == "failed" ? .failed : .content)))
        },
        LaunchableScreen(id: "YO-3", states: ["rest"] + YouScreens.documents.map(\.state)) { arguments in
            AnyView(SourceLaunch(sourceID: YouScreens.documents.first { $0.state == arguments.state }?.id ?? SampleYou.sleepEntry.id))
        },
    ]

    /// YO-3's document states: a named document, one with every markdown mark, and a long one.
    static let documents: [(state: String, id: String)] = [
        ("document", SampleYou.tenancy.id), ("markdown", SampleYou.moveNotes.id), ("long", SampleYou.longDocument.id),
    ]
}

/// YO-2's launcher states.
enum YouSearchState: String, CaseIterable {
    case found, nothing, offline, spent, cited
}

/// The You tab on the sample: the page under a static tab bar (you selected; the other tabs are drawn
/// but this frame has no other page, integrator 26 Oct), inside the You stack so pushes cover the bar.
private struct YouTabLaunch: View {
    let asking: YouSearchState?
    /// YO-4: opens on the map with priya's sheet up.
    let opensNode: Bool
    @State private var data = SampleYou()
    @State private var navigator = YouNavigator()
    @State private var model: YouModel?

    var body: some View {
        YouStack(data: data, navigator: navigator) {
            RSheetHost {
                tab
            }
        }
    }

    private var tab: some View {
        GeometryReader { proxy in
            VStack(spacing: RDimension.space0) {
                if let model {
                    YouPage(model: model, navigator: navigator)
                } else {
                    RColor.backgroundCanvas.task { model = await prepared() }
                }
                // as the shell: on the home indicator's inset, or 12 above the edge on a phone without one
                RTabBar(selection: .constant(.you))
                    .padding(.bottom, max(RDimension.space0, RDimension.space3 - proxy.safeAreaInsets.bottom))
            }
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
    }

    private func prepared() async -> YouModel {
        let scenario: SampleYou.Scenario = asking == .offline ? .offline : (asking == .spent ? .spent : .content)
        let model = YouModel(data: asking == .offline || asking == .spent ? SampleYou(scenario: scenario) : data, nodeRefs: ["maya": SampleYou.priya.ref])
        if opensNode {
            await model.openNode(ref: SampleYou.priya.ref)
        }
        guard let asking else { return model }
        model.query = asking == .nothing ? SampleYou.unansweredQuestion : (asking == .cited ? SampleYou.moveQuestion : SampleYou.sleepQuestion)
        await model.ask()
        return model
    }
}

/// YO-3 on the sample, at its stack's root (YO-2 joins below it in V2.you.d).
private struct SourceLaunch: View {
    let sourceID: String
    @State private var data = SampleYou()
    @State private var navigator = YouNavigator()

    var body: some View {
        YouStack(data: data, navigator: navigator) {
            YouSourceScreen(sourceID: sourceID, data: data, navigator: navigator)
        }
    }
}

/// YO-5 on the sample.
private struct WhatIKnowLaunch: View {
    @State private var model: WhatIKnowModel

    init(scenario: SampleYou.Scenario = .content) {
        _model = State(initialValue: WhatIKnowModel(data: SampleYou(scenario: scenario)))
    }

    var body: some View {
        WhatIKnowPage(model: model, back: {})
    }
}
#endif
