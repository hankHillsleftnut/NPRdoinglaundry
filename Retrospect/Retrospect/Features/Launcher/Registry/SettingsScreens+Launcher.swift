//
//  SettingsScreens+Launcher.swift
//  V2 lane 4, first half (plan-v2.md §3): ST-1 settings, ST-2 daily brief, ST-3 sources, ST-4 a
//  source, opened with `-Screen ST-<n> -State <state> -Data sample`. Dark: listed here and nowhere
//  in the release root. ST-5…ST-9 are the second half's, in `SettingsTrustScreens+Launcher.swift`,
//  so the two settings builders never edit the same file.
//  Each screen opens inside the settings stack on the sample, so its back and its rows work: ST-2
//  opens over ST-1, and its back returns there.
//
#if DEBUG
import SwiftUI

enum SettingsScreens: ScreenGroup {
    static let name = "settings"
    static let screens: [LaunchableScreen] = [
        // G.settings-order (changes 25, 26): the live settings page (SettingsHubV0Page) on the sample
        LaunchableScreen(id: "ST-0", states: ["rest"]) { _ in
            AnyView(SettingsHubLaunch())
        },
        // G.empty-centred (change 27): the invite page in each of its states
        LaunchableScreen(id: "ST.invite", states: InviteSettingsScenario.allCases.map(\.rawValue)) { arguments in
            AnyView(InviteSettingsLaunch(scenario: InviteSettingsScenario(rawValue: arguments.state) ?? .full))
        },
        LaunchableScreen(id: "ST-1", states: ["rest"]) { _ in
            AnyView(SettingsLaunch(path: []))
        },
        LaunchableScreen(id: "ST-2", states: ["rest"]) { _ in
            AnyView(SettingsLaunch(path: [.dailyBrief]))
        },
        LaunchableScreen(id: "ST-3", states: ["rest"]) { _ in
            AnyView(SettingsLaunch(path: [.sources]))
        },
        LaunchableScreen(id: "ST-4", states: SourcePageScenario.allCases.map(\.rawValue)) { arguments in
            AnyView(SourcePageLaunch(scenario: SourcePageScenario(rawValue: arguments.state) ?? .rest))
        },
    ]
}

/// The settings stack on sample data, opened at `path`.
struct SettingsLaunch: View {
    let path: [SettingsRoute]
    @State private var data = SampleSettings()

    var body: some View {
        SettingsStack(data: data, path: path)
    }
}

/// ST-4 at rest, or with one of its two questions open (for stills).
enum SourcePageScenario: String, CaseIterable {
    case rest, disconnect, delete

    var asking: SourcePage.Asking? {
        switch self {
        case .rest: nil
        case .disconnect: .disconnect
        case .delete: .delete
        }
    }
}

/// ST-4 (calendar) over ST-3 over ST-1, on the sample.
struct SourcePageLaunch: View {
    let scenario: SourcePageScenario
    @State private var data = SampleSettings()
    @State private var question: SourcePageLaunchQuestion

    init(scenario: SourcePageScenario) {
        self.scenario = scenario
        _question = State(initialValue: SourcePageLaunchQuestion(scenario.asking))
    }

    var body: some View {
        SettingsStack(data: data, path: [.sources, .source("calendar")])
            .environment(\.sourcePageLaunchQuestion, question)
    }
}

/// ST-0: the live settings page on the sample: the report rows (a sample sender), delete, appearance, the pages,
/// and the big sign out on a sample flow.
struct SettingsHubLaunch: View {
    @State private var deletion = AccountDeletionModel.sample()
    @State private var sender = SampleReportSender(scenario: .online)
    @State private var notes = SampleNoteSender(scenario: .online)
    @State private var flow = SampleSignOutFlow(unsent: 0)

    var body: some View {
        NavigationStack {
            SettingsHubV0Page(
                open: { _ in }, openInvite: {}, signOut: flow, provider: "apple",
                signedInWith: .apple, deletion: deletion, back: {}
            )
            .environment(\.reportSender, sender)
            .environment(\.noteSender, notes)
        }
        // film strips (`-AppearanceAutoplay`): auto, then dark, then light, then auto again, as a finger would pick
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-AppearanceAutoplay") else { return }
            UserDefaults.standard.set(AppearancePreference.auto.rawValue, forKey: AppearancePreference.key)
            for pick in [AppearancePreference.dark, .light, .auto] {
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                UserDefaults.standard.set(pick.rawValue, forKey: AppearancePreference.key)
            }
        }
    }
}

/// ST.invite's states: the invite page as the door answers.
enum InviteSettingsScenario: String, CaseIterable {
    case loading, full, empty, offline, error
}

/// ST.invite: the invite page on a scripted answer (loading never answers).
struct InviteSettingsLaunch: View {
    let scenario: InviteSettingsScenario

    var body: some View {
        NavigationStack {
            InviteSettingsPage(model: InviteListModel { [scenario] in try await Self.answer(scenario) }, back: {})
        }
    }

    private static func answer(_ scenario: InviteSettingsScenario) async throws -> Session.InvitesMine {
        switch scenario {
        case .loading:
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        case .full:
            return Session.InvitesMine(invites: [
                .init(id: "i1", link: URL(string: "https://retrospect.app/i/7KQ2-M4XD"), createdAt: .distantPast, state: .unused, usedBy: nil),
            ])
        case .empty: return Session.InvitesMine(invites: [])
        case .offline: throw Backend.Failure(.offline)
        case .error: throw Backend.Failure(.internal)
        }
    }
}

#Preview("ST-1 settings") { SettingsLaunch(path: []) }
#Preview("ST-2 daily brief") { SettingsLaunch(path: [.dailyBrief]) }
#Preview("ST-3 sources") { SettingsLaunch(path: [.sources]) }
#Preview("ST-4 disconnect") { SourcePageLaunch(scenario: .disconnect) }
#endif
