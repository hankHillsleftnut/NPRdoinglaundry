//
//  JournalOneField.swift
//  O2 A, B (7 Dec, "One way per job"): the journal's foot as the one field (`RRetroField`), in the composer's place
//  and on its margins, 16 above the tab bar. The words stay "message retro…" (O2's question 6 is still open).
//  Return and the lit well send the line; the keyboard stays for the next one. Behind `-DemoInput A|B`; today's
//  composer (`RVoiceComposer`) is still the default, and it stays whenever the journal can listen (`voice`), because
//  the one field has no listening look yet.
//  Not carried over from today's composer, and logged for the pick: the field is one line (T1's field as built), so
//  a long line scrolls sideways instead of growing; the pasted long-note card and the first day's self-typing prompts.
//
//  B, inside the shell: the shell draws the pill (`ShellFootPill`). The journal says what the pill is here (its
//  draft, its send), keeps the pill's room so the thread rests where it did, and sends a line carried from a page
//  with no thread of its own (goals).
//
import SwiftUI

/// The journal's foot: the one field under `-DemoInput A|B`, today's composer otherwise.
struct JournalFoot<Today: View>: View {
    let model: JournalViewModel
    let margin: CGFloat
    @ViewBuilder let today: () -> Today

    var body: some View {
        if JournalOneField.replacesComposer(look: RInputLook.current, voice: model.voice) {
            JournalOneField(model: model, margin: margin)
        } else {
            today()
        }
    }
}

struct JournalOneField: View {
    @Bindable var model: JournalViewModel
    let margin: CGFloat
    @Environment(\.shellFootInput) private var foot

    /// The journal's words, as they are today.
    static let words = "message retro…"
    static let label = "message retro"

    /// The one field stands in for the composer only where the journal types and never listens.
    static func replacesComposer(look: RInputLook, voice: Bool) -> Bool {
        look.usesOneField && !voice
    }

    var body: some View {
        Group {
            if foot != nil {
                // O2 B: the pill is the shell's; this is its room, so the thread's last row rests above it
                Color.clear.frame(height: RRetroField.height)
            } else {
                RRetroField(placeholder: Self.words, label: Self.label, text: $model.draft, verb: .send) { text in
                    Task { await model.send(text) }
                }
                .reportsFocus { model.boxFocused = $0 } // F541: the title follows the box's own focus
            }
        }
        .padding(.horizontal, margin)
        .padding(.bottom, JournalPage.composerBottomPadding)
        .accessibilityIdentifier("journal.composer")
        // O2 B: what the pill is on the journal
        .onAppear(perform: register)
        // O2 B: a line typed on a page with no thread (goals) lands here
        .onChange(of: foot?.carried, initial: true) { _, words in
            guard let words, let foot else { return }
            foot.carried = nil
            // the journal's own unfinished words stay as they are
            Task { await model.send(words, keepsDraft: true) }
        }
    }

    private func register() {
        guard let foot else { return }
        let model = model
        foot.set(ShellFootInput.Entry(
            placeholder: Self.words,
            label: Self.label,
            text: Binding(get: { model.draft }, set: { model.draft = $0 }),
            verb: .send,
            submit: { text in Task { await model.send(text) } },
            focus: { model.boxFocused = $0 }
        ), for: .journal)
    }
}
