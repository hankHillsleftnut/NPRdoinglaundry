@testable import Retrospect
import Testing

/// "help improve retro": what the switch says is what the app does (contract 00 §5b).
struct UsageSharingTests {
    @Test("the switch's words: plain, lowercase, and honest about what is sent and what never is")
    func copy() {
        #expect(UsageSharingGroup.title == "help improve retro")
        #expect(UsageSharingGroup.subline == "sends which pages you open and which buttons you tap. never your words.")
        for words in [UsageSharingGroup.title, UsageSharingGroup.subline] {
            #expect(words == words.lowercased())
            #expect(!words.contains("\u{2014}"), "no em dash")
        }
    }

    @Test("the switch is on by default and stored on the phone under one key")
    func preference() {
        #expect(Platform.Diagnostics.UsagePreference.defaultValue)
        #expect(Platform.Diagnostics.UsagePreference.key == "diagnostics.helpImproveRetro")
    }
}
