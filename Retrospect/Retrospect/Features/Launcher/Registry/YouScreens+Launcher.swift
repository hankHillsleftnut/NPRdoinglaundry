//
//  YouScreens+Launcher.swift
//  V2 lane 3 (plan-v2.md §3): YO-1 you, YO-2 search, YO-3 a source, YO-4 a node, YO-5 what i know
//  about you, opened with `-Screen YO-<n> -State <state> -Data sample`. Dark: listed here and
//  nowhere in the release root.
//
//  States: YO-1 `rest`; YO-2 `found`, `cited` (a real-shaped answer: change 21), `nothing` (c:answer/abstained
//  K24-0), `empty`, `searching`, `sources`, `live`, `failed`, `offline`, `spent` (the wait and its ends: change 17); YO-3 `rest` (no edit from You, founder 27
//  Oct), `document` (a named document: change 22), `markdown` and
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
        LaunchableScreen(id: "YO-1", states: ["rest", "live"]) { arguments in
            AnyView(YouTabLaunch(asking: nil, opensNode: false, live: arguments.state == "live"))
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
    /// Y.live-steps: `empty` (nothing asked), `searching` (the first second, held), `sources` (the sources
    /// found so far, held), `live` (a whole search at a real pace: the film), `failed`.
    case empty, searching, sources, live, failed
    /// PW.everyone: the answer needs a plan: the line says so (no plans rise on a sample page).
    case needsPlan

    var scenario: SampleYou.Scenario {
        switch self {
        case .offline: .offline
        case .spent: .spent
        case .failed: .failed
        case .needsPlan: .needsPlan
        case .searching: .held(found: false)
        case .sources: .held(found: true)
        case .live: .paced
        case .found, .nothing, .cited, .empty: .content
        }
    }

    var question: String {
        switch self {
        case .nothing: SampleYou.unansweredQuestion
        case .found, .offline, .spent, .failed, .needsPlan: SampleYou.sleepQuestion
        case .cited, .searching, .sources, .live, .empty: SampleYou.moveQuestion
        }
    }
}

/// The You tab on the sample: the page under a static tab bar (you selected; the other tabs are drawn
/// but this frame has no other page, integrator 26 Oct), inside the You stack so pushes cover the bar.
private struct YouTabLaunch: View {
    let asking: YouSearchState?
    /// YO-4: opens on the map with priya's sheet up.
    let opensNode: Bool
    /// F256 `live`: YO-1 as the live tab opens it (no named orbs; rows and labels arrive late), built
    /// at once so the film shows the first frame and everything after it.
    var live = false
    /// One seam for the page and what it pushes, so YO-5 shows the areas the map is labelled by.
    @State private var data: SampleYou
    @State private var navigator = YouNavigator()
    @State private var model: YouModel?

    init(asking: YouSearchState?, opensNode: Bool, live: Bool = false) {
        self.asking = asking
        self.opensNode = opensNode
        self.live = live
        _data = State(initialValue: live ? SampleYou(scenario: .liveRest) : SampleYou())
    }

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
        if live {
            // the page loads itself on appear, as the live root does when the tab shows
            return YouModel(data: data)
        }
        guard let asking else {
            let model = YouModel(data: data, nodeRefs: ["maya": SampleYou.priya.ref])
            if opensNode {
                await model.openNode(ref: SampleYou.priya.ref)
            }
            return model
        }
        // the held states stay at their moment: their stage clock never ticks
        let holds = asking == .searching || asking == .sources
        let pause: @Sendable (Duration) async throws -> Void = { wait in try await Task.sleep(for: holds ? .seconds(3600) : wait) }
        let model = YouModel(data: SampleYou(scenario: asking.scenario), nodeRefs: ["maya": SampleYou.priya.ref], pause: pause)
        guard asking != .empty else { return model }
        model.query = asking.question
        switch asking {
        case .searching, .sources:
            // the answer never comes: ask, and show the page as it waits
            Task { await model.ask() }
            await Task.yield()
        case .live:
            // the page first, then the search, so the film shows the press and everything after it
            Task {
                try? await Task.sleep(for: .milliseconds(1500))
                await model.ask()
            }
        default:
            await model.ask()
        }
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
