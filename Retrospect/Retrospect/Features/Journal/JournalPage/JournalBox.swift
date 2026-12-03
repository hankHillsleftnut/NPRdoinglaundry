//
//  JournalBox.swift
//  The journal's message box (change 5 · F85: what you type is sent into the thread), pinned over the thread.
//  F576 (founder, 3 Dec): with an ear it listens too. A tap on the mic opens the phone's own ear. F578 (founder,
//  3 Dec: "I wanted the same voice animation that we use in the onboarding"): it listens exactly as onboarding's
//  questions do (`RVoiceComposer.voiceAnswer`: the bars in the box, the F257 glow behind it); a tap on the mic
//  again, or a quiet, leaves the words in the field beside the lit send. When the mic can't be used, one raised
//  card over the box says why.
//
import SwiftUI

struct JournalBox: View {
    @Bindable var model: JournalViewModel
    let margin: CGFloat
    /// F345: what the empty, unfocused box types to itself (the first day).
    let prompts: [String]
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            if let note = model.voiceNote, !model.isWriting {
                JournalVoiceNoteCard(note: note)
                    .padding(.horizontal, margin)
                    .rBlurReplace()
            }
            box
                // the overlay proposes the page height; the bar keeps its own until it is the page
                .fixedSize(horizontal: false, vertical: !model.isWriting)
                .padding(.horizontal, model.isWriting ? RDimension.space0 : margin)
                .padding(.bottom, model.isWriting ? RDimension.space0 : JournalPage.composerBottomPadding)
                .accessibilityIdentifier("journal.composer")
        }
        .rAnimation(RMotion.sheet, value: model.isWriting)
        .rAnimation(RMotion.sheet, value: model.voiceNote)
        // the ear opens on a tap and closes by itself (a quiet, a call): either way the box moves on the same spring
        .rAnimation(RMotion.sheet, value: model.composerMode)
        // typing (or the heard words landing) answers the mic's note
        .onChange(of: model.draft) { model.voiceNote = nil }
        // the brief's sheet covering the page, or anything starting to play, closes the mic: the ear and the
        // player never share the audio session, and Retro's voice is never taken for the person's words
        .onChange(of: model.playerShown) { _, shown in
            if shown {
                model.closeVoice()
            }
        }
        .onChange(of: model.playback?.state) { _, state in
            if state == .playing || state == .buffering {
                model.closeVoice()
            }
        }
        // back in the app: the mic may have been allowed in Settings, or the speech model finished downloading
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.rereadVoice()
            }
        }
    }

    /// With an ear its mic listens, with onboarding's own look (F578).
    private var box: RVoiceComposer {
        let box = RVoiceComposer(mode: composerMode, text: $model.draft, voice: model.voice) { text in
            Task { await model.send(text) }
        }
        .typingPrompts(prompts)
        .reportsFocus { [model] in model.boxFocused = $0 } // F541: the title follows the box's own focus
        guard model.voice else { return box }
        // onboarding's listening, unchanged: the bars and the glow read the level live each frame
        return box.voiceAnswer { [model] in model.voiceLevel }
    }

    /// The composer's mode is the model's; the mic's taps go through it, so the ear opens and closes with them.
    private var composerMode: Binding<RVoiceComposer.Mode> {
        Binding(
            get: { model.composerMode },
            set: { mode in
                if mode == .listening {
                    model.talk()
                } else if model.composerMode == .listening {
                    model.stopTalking()
                } else {
                    model.composerMode = mode
                }
            }
        )
    }
}

/// F576: why the mic can't be used, on its own raised card over the box (nothing shows through it). The mic being
/// off carries the way to Settings; typing works meanwhile.
private struct JournalVoiceNoteCard: View {
    let note: JournalVoice.Note
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space1) {
            Text(note.line)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if note == .micOff {
                Button {
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settings)
                    }
                } label: {
                    Text("open settings")
                        .rText(.label)
                        .foregroundStyle(RColor.textPrimary)
                        .frame(minHeight: RDimension.sizeTouchTarget)
                }
                .rPress(small: true)
                .accessibilityIdentifier("journal.voice.openSettings")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, RDimension.space5)
        .padding(.vertical, RDimension.space3)
        .rRaised(RDimension.radiusCard)
        .onAppear { AccessibilityNotification.Announcement(note.line).post() }
        .accessibilityIdentifier("journal.voice.note")
    }
}
