import SwiftUI

struct DailyBriefV0Page: View {
    let data: any Flows.AccountData
    let back: () -> Void
    @State private var saving = false
    @State private var failure: Backend.Failure?

    var body: some View {
        SettingsPageFrame(title: "daily brief", back: back) {
            SettingsSwitchRow(
                title: "each morning", subline: "a short brief, made from yesterday", isOn: isOn
            )
            .disabled(saving || data.state.account?.briefEnabled == nil)
            .accessibilityIdentifier("dailyBrief.enabled")
            if let line = Self.errorLine(for: failure) {
                Text(line)
                    .rText(.label)
                    .foregroundStyle(RColor.textSecondary)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                    .accessibilityIdentifier("dailyBrief.error")
            }
        }
    }

    private var isOn: Binding<Bool> {
        Binding { data.state.account?.briefEnabled ?? false } set: { enabled in
            guard !saving else { return }
            failure = nil
            saving = true
            Task {
                defer { saving = false }
                do {
                    try await data.setBrief(enabled: enabled)
                } catch is CancellationError {
                    return
                } catch {
                    failure = (error as? Backend.Failure) ?? .init(.transport)
                }
            }
        }
    }

    static func errorLine(for failure: Backend.Failure?) -> String? {
        guard let failure else { return nil }
        return failure.kind == .offline ? "you're offline" : "retro couldn't save that. try again."
    }
}
