import SwiftUI

struct DailyBriefV0Page: View {
    let data: any Flows.AccountData
    let back: () -> Void
    @State private var saving = false
    @State private var failure: Backend.Failure?

    static let couldntLoad = "retro couldn't load this."
    static let offlineNotLoaded = "you're offline. connect to see this."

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
            if let line = Self.loadLine(for: data.state) {
                REmptyLine(line: line, symbol: "sun.horizon", action: .init(title: "try again") { Task { await data.refresh() } })
                    .accessibilityIdentifier("dailyBrief.loadFailed")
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
                    let failed = Self.failure(from: error)
                    failure = failed
                    if let line = Self.errorLine(for: failed) {
                        AccessibilityNotification.Announcement(line).post()
                    }
                }
            }
        }
    }

    /// What a refused save becomes: the client's own failure, or a transport failure for anything else.
    static func failure(from error: Error) -> Backend.Failure {
        (error as? Backend.Failure) ?? .init(.transport)
    }

    static func errorLine(for failure: Backend.Failure?) -> String? {
        guard let failure else { return nil }
        return failure.kind == .offline ? "you're offline" : "retro couldn't save that. try again."
    }

    /// Why the switch is greyed when there is no account to show: the read failed, or it was offline with nothing kept.
    /// nil while loading or once there is an account.
    static func loadLine(for state: Flows.AccountState) -> String? {
        guard state.account == nil else { return nil }
        switch state {
        case .loading, .content, .offline(.some): return nil
        case .offline(nil): return offlineNotLoaded
        case .failed: return couldntLoad
        }
    }
}
