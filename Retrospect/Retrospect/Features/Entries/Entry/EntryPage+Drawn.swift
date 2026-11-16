//
//  EntryPage+Drawn.swift
//  V2.journal J2b: JR-4's drawn parts on the entry page, each behind its `EntryCapabilities` flag.
//  Rest (N51-0): "edit" in the bar; your words and the meta line; 32 under them "what i took from
//  this"; "delete entry" at the foot, 32 off the bottom. Editing (N8R-0): "cancel · edit this entry ·
//  save", the words in the sunken field with the caret, "retro reads it again when you save" 8 under;
//  nothing else; escape cancels the edit. Delete (NAB-0): RDialog over the page, "delete it" pops back
//  (once), and the host plays the warning haptic.
//  "show it in the conversation ›" stays hidden even here (no drawn landing, J-17).
//
import SwiftUI

extension EntryPage {
    /// The bar: back only in the cut; "edit" when editing is on; the editing bar while editing.
    var barVariant: RTopBar.Entry {
        guard let drawn, model.capabilities.edit, case let .shown(words, _, _) = model.state else {
            return .back(back: back)
        }
        let kept = drawn.words(words)
        if drawn.edit.editing {
            return .editing(
                canSave: drawn.canSave(from: kept),
                cancel: { withAnimation(RMotion.standard(RNumber.motionDurationBase)) { drawn.cancelEdit() } },
                save: { withAnimation(RMotion.standard(RNumber.motionDurationBase)) { drawn.save() } }
            )
        }
        return .rest(back: back, edit: { withAnimation(RMotion.standard(RNumber.motionDurationBase)) { drawn.beginEdit(from: kept) } })
    }

    @ViewBuilder
    func drawnContent(_ drawn: EntryDrawnModel, words: String, meta: String, standing: EntryPageModel.Standing) -> some View {
        let kept = drawn.words(words)
        @Bindable var drawn = drawn
        VStack(alignment: .leading, spacing: RDimension.space8) {
            VStack(alignment: .leading, spacing: RDimension.space2) {
                REntryWords(text: kept, draft: $drawn.edit.draft, editing: drawn.edit.editing)
                    .accessibilityIdentifier("entry.words")
                if drawn.edit.editing {
                    Text(EntryDrawnModel.editingNote)
                        .rText(.metaLine)
                        .foregroundStyle(RColor.textLabel)
                        .padding(.top, RDimension.space3)
                } else {
                    metaLine(meta, standing: standing)
                }
                if let note = drawn.deleteNote, !drawn.edit.editing {
                    Text(note.line)
                        .rText(.metaLine)
                        .foregroundStyle(RColor.statusDangerText)
                        .padding(.top, RDimension.space3)
                        .accessibilityIdentifier("entry.deleteNote")
                }
            }
            if model.capabilities.took, !drawn.edit.editing {
                TookSectionView(section: drawn.section(for: standing)) { id in drawn.notRight(id) }
            }
        }
        .onAppear { drawn.applyStart(words: kept) }
        // the line appears silently after the dialog closes: VoiceOver reads it each time a delete didn't happen
        .onChange(of: drawn.noteCount) {
            if let note = drawn.deleteNote {
                AccessibilityNotification.Announcement(note.line).post()
            }
        }
    }

    /// Only an entry the server has can be deleted: one still on the phone, or one that didn't send, has no copy there.
    static func canDelete(_ standing: EntryPageModel.Standing) -> Bool {
        standing == .sent || standing == .read
    }

    /// "delete entry" at the foot, outside the scroll (N52-0: 32 off the screen's bottom edge, the screen
    /// margin each side). Paper measures the 32 from the frame's bottom, so the safe area's bottom inset is
    /// taken back (the 44 row still clears the home indicator; on SE, with no inset, it is 32 as drawn).
    @ViewBuilder
    func deleteRow(bottomInset: CGFloat) -> some View {
        if let drawn, model.capabilities.delete, !drawn.edit.editing, case let .shown(_, _, standing) = model.state,
           Self.canDelete(standing) {
            DestructiveRow(title: drawn.inFlight ? "deleting…" : "delete entry") { drawn.askDelete() }
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.bottom, RDimension.space8 - bottomInset)
                .transition(.opacity)
        }
    }
}

/// The delete dialog and "not right"'s haptic, on the page. Delete's warning haptic belongs to the
/// host that pops the page (it outlives the pop; `EntryScreen.onDelete`).
struct EntryDrawnPresentation: ViewModifier {
    let model: EntryPageModel
    let drawn: EntryDrawnModel?

    func body(content: Content) -> some View {
        if let drawn {
            @Bindable var drawn = drawn
            content
                // Keep the page's AX boundary stable when it leaves and re-enters the modal's reach;
                // an implicit group can give a restored child button the whole page's frame.
                .accessibilityElement(children: .contain)
                // the page behind the dialog is out of VoiceOver's reach while it asks (modal)
                .accessibilityHidden(drawn.hidesPageFromVoiceOver)
                .rDialog(isPresented: $drawn.showsDelete) {
                    RDialog(
                        title: EntryDrawnModel.dialogTitle,
                        line: EntryDrawnModel.dialogLine,
                        confirmTitle: EntryDrawnModel.dialogConfirm,
                        confirm: { Task { await drawn.confirmDelete() } },
                        cancel: { drawn.keep() }
                    )
                }
                .sensoryFeedback(RHaptic.confirm, trigger: drawn.notedCount)
        } else {
            content
        }
    }
}
