//
//  InviteCodeEntry.swift
//  Change 40 (F149): typing the code. The founder's phone showed characters up to 0.63 s late: every key
//  re-ran the whole page and redrew the ticket (its bend, its group, both shadows), and each character
//  arrived through a blur. So the tiles and the hidden field are this one small view, laid over the stub:
//  it is the only thing that reads the code, so a key redraws the tiles and nothing else.
//
import SwiftUI

struct InviteCodeEntry: View {
    let model: InviteModel
    let geometry: TicketGeometry
    var typing: FocusState<Bool>.Binding
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl

    var body: some View {
        #if DEBUG
        InviteTypingProbe.tiles += 1
        #endif
        return ZStack(alignment: .topLeading) {
            RTicketStubColumn(geometry: geometry, date: model.stubDate, label: model.stubLabel, words: false) {
                RTicketTiles(
                    tiles: model.tiles, slots: model.tileSlots, width: RTicketStubColumn<EmptyView>.rowWidth(geometry), typed: true
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            field
        }
        .frame(width: geometry.width, height: geometry.height, alignment: .topLeading)
        .onChange(of: voiceOver || switchControl, initial: true) { _, slow in model.slowKeys = slow }
        // change 41 · F214: a light tick for each character that lands (not for deletes), here in the small view
        .sensoryFeedback(RHaptic.select, trigger: model.tiles) { old, new in new.count > old.count }
    }

    /// The hidden field the tiles read from: any tap on the stub focuses it, never selecting text.
    private var field: some View {
        // Bound straight to the model: whatever the field holds is read whole and normalised onto
        // the tiles, so a refused character (a dash, a space) never leaves the field and the tiles
        // disagreeing. (A separate @State copy written back in onChange lost later keystrokes.)
        TextField("", text: Binding(get: { model.tiles }, set: { model.setCode($0) }))
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .textContentType(.none)
            .submitLabel(.go)
            // return checks 8 or 13 characters now, and means it: a wrong code shakes and clears
            .onSubmit { Task { await model.submitTyped(insisted: true) } }
            .focused(typing)
            .disabled(model.codeLocked)
            .foregroundStyle(Color.clear) // the tiles show the characters; the field's own never show through
            .tint(Color.clear)
            .opacity(0.02) // literal-ok: a field must stay in the hierarchy to keep focus
            .frame(width: geometry.width, height: geometry.stubHeight)
            .contentShape(Rectangle())
            .offset(y: geometry.perforationY + TicketGeometry.holeRowHeight / 2)
            .accessibilityLabel(TicketCode.progressLabel(model.tiles))
            .accessibilityValue(TicketCode.spelled(model.tiles))
            .accessibilityIdentifier("ticket.field")
    }
}

#if DEBUG
/// Counts what a keystroke redraws, for the typing-lag test: the tiles' view may run, the page's ticket must not.
@MainActor
enum InviteTypingProbe {
    static var tiles = 0
    static var page = 0
}
#endif
