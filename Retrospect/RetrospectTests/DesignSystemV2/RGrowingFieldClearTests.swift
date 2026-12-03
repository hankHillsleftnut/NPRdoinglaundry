@testable import Retrospect
import Testing

/// F513: the sent words leave the box. The bar's field is made new by a send, which the bar counts itself,
/// and by nothing the person does in the field (select-all delete, cut and undo keep their undo history).
@MainActor
struct RGrowingFieldClearTests {
    @Test("every send makes the field new, a one-character send too")
    func sendResets() {
        #expect(RVoiceComposer.cornerTap(voice: true, mode: .muted, text: "k") == .send)
        #expect(RVoiceComposer.fieldReset(after: .send, from: 0) == 1)
        #expect(RVoiceComposer.fieldReset(after: .send, from: 1) == 2)
    }

    @Test("switching between talking and typing, or a corner with nothing to do, keeps the field")
    func otherTapsKeepTheField() {
        #expect(RVoiceComposer.fieldReset(after: .toggle(to: .listening), from: 3) == 3)
        #expect(RVoiceComposer.fieldReset(after: .toggle(to: .muted), from: 3) == 3)
        #expect(RVoiceComposer.fieldReset(after: .none, from: 3) == 3)
    }
}
