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
}
