import Foundation
@testable import Retrospect
import Testing

@MainActor
struct DailyBriefV0Tests {
    @Test func errorLineAndUnknownValue() {
        #expect(DailyBriefV0Page.errorLine(for: nil) == nil)
        #expect(DailyBriefV0Page.errorLine(for: .init(.offline)) == "you're offline")
        #expect(DailyBriefV0Page.errorLine(for: .init(.internal)) == "retro couldn't save that. try again.")
        #expect(DailyBriefV0Page.errorLine(for: .init(.transport)) == "retro couldn't save that. try again.")
        #expect(SettingsHubV0Page.briefValue(true) == "on")
        #expect(SettingsHubV0Page.briefValue(false) == "off")
        #expect(SettingsHubV0Page.briefValue(nil) == "")
    }

    @Test func aGreyedSwitchSaysWhyWhenTheAccountIsNotThere() {
        let account = Flows.Account(Backend.Account(
            signedInWith: .apple, plan: nil, deletion: .init(needsAppleConfirmation: false), memberSince: nil, briefEnabled: true
        ))
        #expect(DailyBriefV0Page.loadLine(for: .loading) == nil)
        #expect(DailyBriefV0Page.loadLine(for: .content(account)) == nil)
        #expect(DailyBriefV0Page.loadLine(for: .offline(account)) == nil)
        #expect(DailyBriefV0Page.loadLine(for: .offline(nil)) == "you're offline. connect to see this.")
        #expect(DailyBriefV0Page.loadLine(for: .failed(.server)) == "retro couldn't load this.")
    }

    @Test func aRefusedSaveBecomesTheFailureTheLineAndTheAnnouncementSpeak() {
        #expect(DailyBriefV0Page.failure(from: Backend.Failure(.offline)).kind == .offline)
        #expect(DailyBriefV0Page.failure(from: URLError(.notConnectedToInternet)).kind == .transport)
        let line = DailyBriefV0Page.errorLine(for: DailyBriefV0Page.failure(from: URLError(.timedOut)))
        #expect(line == "retro couldn't save that. try again.")
    }

    @Test func theHubDrawsTheBriefRowWithItsValue() {
        let on = Flows.Account(Backend.Account(
            signedInWith: .apple, plan: nil, deletion: .init(needsAppleConfirmation: false), memberSince: nil, briefEnabled: true
        ))
        if case let .value(text) = SettingsHubV0Page.trailing(for: .dailyBrief, account: on) {
            #expect(text == "on")
        } else {
            Issue.record("the brief row shows its value")
        }
        if case .nav = SettingsHubV0Page.trailing(for: .account, account: on) {} else {
            Issue.record("the account row opens a page")
        }
    }
}
