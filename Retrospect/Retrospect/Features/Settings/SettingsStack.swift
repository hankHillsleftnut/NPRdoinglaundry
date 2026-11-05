//
//  SettingsStack.swift
//  V2.settings: the settings pages as one push stack (journey map 06: ST-1 pushes ST-2 … ST-9, each
//  page's back returns). Typed routes only. Dark: the launcher is the only way in (the YO-1 picture
//  and the drawer foot are the wiring PR's). The first half (ST-1 … ST-4) is built here; the second
//  half's pages come from `SettingsDestinations.trust` in `SettingsDestinations+Trust.swift`.
//
import SwiftUI

/// Every page the settings stack can push.
enum SettingsRoute: Hashable {
    case dailyBrief
    case sources
    case source(Flows.Settings.Source.ID)
    case privacy
    case howStraight
    case voice
    case learned
    case account
}

/// The page each route shows, or nil while it isn't built (its row does nothing yet).
@MainActor
enum SettingsDestinations {
    struct Context {
        let data: (any Flows.SettingsData)?
        let open: (SettingsRoute) -> Void
        let back: () -> Void
        /// Closes this route only if it is still the top page (an awaited action ending after the
        /// person already went back must not pop the page under it).
        var close: (SettingsRoute) -> Void = { _ in }
        /// ST-9's sign-out flow, when the host owns one (the demo hears it end); nil: the page's own sample.
        var signOut: (any SignOutFlowing)?
        var signedInWith: Backend.Account.SignedInWith = .unknown
        /// Raises a sheet over the shell (ST-2 "play today's" → JR-2), when the host can; nil: inert.
        var present: ((AppSheet) -> Void)?
        let sources: any Flows.SourcesData

        init(
            data: any Flows.SettingsData, open: @escaping (SettingsRoute) -> Void, back: @escaping () -> Void,
            close: @escaping (SettingsRoute) -> Void = { _ in }, signOut: (any SignOutFlowing)? = nil,
            present: ((AppSheet) -> Void)? = nil, sources: (any Flows.SourcesData)? = nil
        ) {
            self.data = data
            self.open = open
            self.back = back
            self.close = close
            self.signOut = signOut
            self.present = present
            self.sources = sources ?? data
        }

        init(
            sources: any Flows.SourcesData, open: @escaping (SettingsRoute) -> Void, back: @escaping () -> Void,
            close: @escaping (SettingsRoute) -> Void = { _ in }
        ) {
            data = nil
            self.sources = sources
            self.open = open
            self.back = back
            self.close = close
        }
    }

    static func view(for page: SettingsRoute, in context: Context) -> AnyView? {
        switch page {
        case .dailyBrief, .sources, .source:
            first(page, in: context)
        case .privacy, .howStraight, .voice, .learned, .account:
            trust(page, in: context)
        }
    }

    static func isBuilt(_ page: SettingsRoute, data: any Flows.SettingsData) -> Bool {
        view(for: page, in: Context(data: data, open: { _ in }, back: {})) != nil
    }

    /// ST-2's "play today's": today's brief over the shell (JR-2), when it is built and the host can raise it.
    private static func playToday(_ context: Context) -> (() -> Void)? {
        guard let present = context.present, AppRoutes.isBuilt(.brief(id: nil)) else { return nil }
        return { present(.brief(id: nil)) }
    }

    /// ST-2 … ST-4 (this half).
    private static func first(_ page: SettingsRoute, in context: Context) -> AnyView? {
        switch page {
        case .dailyBrief:
            context.data.map { AnyView(DailyBriefPage(data: $0, back: context.back, playToday: playToday(context))) }
        case .sources, .source:
            sourcesView(for: page, data: context.sources, open: context.open, back: context.back, close: context.close)
        default:
            nil
        }
    }

    /// The live host has only sources data; it does not manufacture sample brief or voice settings.
    static func sourcesView(
        for page: SettingsRoute, data: any Flows.SourcesData, open: @escaping (SettingsRoute) -> Void,
        back: @escaping () -> Void, close: @escaping (SettingsRoute) -> Void = { _ in }
    ) -> AnyView? {
        switch page {
        case .sources:
            AnyView(SourcesPage(data: data, open: open, back: back))
        case let .source(id):
            data.source(id)?.hasPage == true
                ? AnyView(SourcePage(data: data, id: id, back: back) { close(.source(id)) })
                : nil
        default: nil
        }
    }
}

struct SettingsStack: View {
    let data: any Flows.SettingsData
    /// ST-1's back: where settings was opened from.
    var leave: () -> Void = {}
    @State private var path: [SettingsRoute]

    init(
        data: any Flows.SettingsData,
        path: [SettingsRoute] = [],
        leave: @escaping () -> Void = {}
    ) {
        self.data = data
        self.leave = leave
        _path = State(initialValue: path)
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsHubPage(data: data, open: open, back: leave)
                .navigationDestination(for: SettingsRoute.self) { page in
                    SettingsDestinations.view(for: page, in: context)
                }
        }
    }

    private var context: SettingsDestinations.Context {
        SettingsDestinations.Context(data: data, open: open, back: back, close: close)
    }

    private func open(_ page: SettingsRoute) {
        guard SettingsDestinations.isBuilt(page, data: data) else { return }
        path.append(page)
    }

    private func close(_ route: SettingsRoute) {
        guard path.last == route else { return }
        path.removeLast()
    }

    private func back() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }
}
