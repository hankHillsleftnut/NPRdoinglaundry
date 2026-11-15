//
//  InviteScreens+Launcher.swift
//  The invite gate in the launcher (T02): `-Screen PI1 -State promise` and the rest of `InviteScenario.pi1`,
//  on sample data. PI2's states (`-Screen PI2 -State ready|printing|tearing|sealing|torn|youreIn|…`) are the same page further along.
//
#if DEBUG
import SwiftUI

extension ScreenRegistry {
    static let inviteScreens: [LaunchableScreen] = [
        LaunchableScreen(id: "PI1", states: InviteScenario.pi1.map(\.rawValue)) { arguments in
            AnyView(InviteLaunch(scenario: InviteScenario(rawValue: arguments.state) ?? .promise))
        },
        LaunchableScreen(id: "PI2", states: InviteScenario.pi2.map(\.rawValue)) { arguments in
            AnyView(InviteLaunch(scenario: InviteScenario(rawValue: arguments.state) ?? .ready))
        },
    ]
}

/// The invite page on the sample source for one scenario, the way the app will mount it.
struct InviteLaunch: View {
    @State private var model: InviteModel
    private let scenario: InviteScenario

    init(scenario: InviteScenario) {
        self.scenario = scenario
        _model = State(initialValue: InviteModel.sample(scenario))
    }

    var body: some View {
        InviteScreen(model: model, sampleTaps: true, printStill: scenario == .printing ? 0.5 : nil, tear: scenario == .tearing ? 0.4 : 0)
            .task {
                guard scenario == .typedSignedOutPlay else { return }
                await Self.typeSampleCode(into: model)
            }
    }

    /// Film strips (change 39): the sample code typed a key at a time, the same way every take.
    private static func typeSampleCode(into model: InviteModel) async {
        try? await Task.sleep(for: .seconds(2))
        for count in 1 ... SampleInvite.code.count {
            model.setCode(String(SampleInvite.code.prefix(count)))
            try? await Task.sleep(for: .milliseconds(190))
        }
    }
}

#Preview("invite · promise") { InviteLaunch(scenario: .promise) }
#Preview("invite · typed") { InviteLaunch(scenario: .typed) }
#Preview("invite · first screen (signed out)") { InviteLaunch(scenario: .typedSignedOut) }
#Preview("invite · used") { InviteLaunch(scenario: .used) }
#Preview("invite · ready") { InviteLaunch(scenario: .ready) }
#Preview("invite · you're in") { InviteLaunch(scenario: .youreIn) }
#endif
