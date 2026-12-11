//
//  RRetroField.swift
//  O2 (7 Dec, canvas test "One way per job": the same input everywhere). Today there are three text inputs: the
//  journal's "message retro…" (a raised 56 bar with a 32 corner), You's "ask anything about yourself" (a sunken 48
//  field, mic first, a clear ×) and the session's pill that becomes a field (T1). This is the one field for all of
//  them, T1's field as built in the Retro Demo: a raised 56 pill, radius 28, the words 20 in, and one 40 well 8 in
//  (concentric: 20 + 8 = 28) that is a mic while the field is empty and the lit send from the first word.
//  One keyboard behaviour: a tap anywhere on the pill raises it; a scroll, a tap outside, the mic, or Return on an
//  empty field lowers it, and the words typed so far are kept. One Return: the page's verb (send keeps the keyboard
//  for the next line, search lowers it). No clear ×: words are deleted with the keyboard. Each page keeps its words.
//
//  B was graded 8 on 7 Dec and is the default: one pill pinned to the foot of every page (the shell draws it,
//  `ShellFootPill`); You's ask moves to the foot. A debug build can still pick `-DemoInput today|A` (`RInputLook`):
//  today's three inputs, or A, this field in each page's own place.
//
import SwiftUI

/// O2: which text input the pages draw. `-DemoInput today|A|B`, read once at launch. B (graded 8) is the default,
/// and a release build is always B.
enum RInputLook: String, CaseIterable {
    /// Today: the journal's composer, You's sunken search field, the session's pill. Three looks.
    case today
    /// O2 A: the one field, in each page's own place (the journal's foot, under You's title, the session's pill).
    case one = "A"
    /// O2 B: the one field as a pill pinned to the foot of every page; You's ask moves to the foot.
    case foot = "B"

    /// A and B both draw the one field; today draws the three old ones.
    var usesOneField: Bool {
        self != .today
    }

    /// B: the shell pins one pill to the foot of every page.
    var pinsToFoot: Bool {
        self == .foot
    }

    static let flag = "-DemoInput"

    /// The value after `-DemoInput` ("a" and "b" count too). Anything else, or no flag, is B, the default.
    static func parse(_ arguments: [String]) -> RInputLook {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return .foot }
        let asked = arguments[index + 1].lowercased()
        return allCases.first { $0.rawValue.lowercased() == asked } ?? .foot
    }

    static let current: RInputLook = {
        #if DEBUG
        return parse(ProcessInfo.processInfo.arguments)
        #else
        return .foot
        #endif
    }()
}

struct RRetroField: View {
    /// What Return and the lit well do on this page.
    enum Verb: Equatable {
        /// The journal, a session: the line is sent, the field empties and the keyboard stays for the next line.
        case send
        /// You: the question is asked, it stays in the field and the keyboard lowers.
        case search
    }

    /// O2 standard row 1 (T1 as built). The pill is the well plus its inset above and below: 40 + 2 × 8 = 56.
    /// The well: 40 (the send, or the mic).
    static let well = RDimension.sizeComposerWell
    /// The well sits 8 in from the pill's edge, so its 20 radius plus the 8 is the pill's 28 (concentric).
    static let wellInset = RDimension.space2
    /// The pill: 56 tall.
    static let height = well + 2 * wellInset
    /// The pill's corner: 28, half its height.
    static let radius = RDimension.radiusComposer
    /// The words start 20 in from the pill's leading edge (the composer's own inset).
    static let wordsInset = RDimension.space5
    /// O2 standard row 7: new words come in 50 ms after the old ones have left (out 140, then in 140).
    static let wordsLag = 0.05

    let placeholder: String
    /// What VoiceOver calls the field ("message retro"); the placeholder when not given.
    var label: String?
    @Binding var text: String
    var verb: Verb = .send
    /// O2 B, the sessions page: the pill is a button there (N1.7: no typing on that page). Its words are a label
    /// in the text colour, a tap does this, and there is no well. Nil everywhere else: the pill is the field.
    var opens: (() -> Void)?
    /// Return, or the lit well, with words in the field.
    var onSubmit: (String) -> Void = { _ in }
    /// The mic well, tapped while the keyboard is down: the field takes focus (the keyboard carries dictation),
    /// then this is called, for a host that can listen.
    var onMic: () -> Void = {}
    /// Told when this field takes or loses focus (the journal's title follows it, F541).
    var onFocus: (Bool) -> Void = { _ in }
    /// O2 B: when this changes, the field lowers its keyboard (a tap outside the pill). The words stay.
    var lowerSignal = 0

    func lowers(on signal: Int) -> Self {
        var field = self
        field.lowerSignal = signal
        return field
    }

    func reportsFocus(_ report: @escaping (Bool) -> Void) -> Self {
        var field = self
        field.onFocus = report
        return field
    }

    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    init(
        placeholder: String,
        label: String? = nil,
        text: Binding<String>,
        verb: Verb = .send,
        opens: (() -> Void)? = nil,
        onMic: @escaping () -> Void = {},
        onSubmit: @escaping (String) -> Void = { _ in }
    ) {
        self.placeholder = placeholder
        self.label = label
        _text = text
        self.verb = verb
        self.opens = opens
        self.onMic = onMic
        self.onSubmit = onSubmit
    }

    /// Words in the field: something other than spaces. The well is the lit send; Return is the page's verb.
    static func hasWords(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What a tap on the well does.
    enum WellTap: Equatable {
        /// Words in the field: the page's verb.
        case submit
        /// Empty, keyboard up: lower it (T1's "back to voice"). The draft is kept.
        case lower
        /// Empty, keyboard down: raise it, then the host's own listening if it has one.
        case raise
    }

    static func wellTap(text: String, focused: Bool) -> WellTap {
        if hasWords(text) {
            return .submit
        }
        return focused ? .lower : .raise
    }

    /// Whether the keyboard stays after Return with words in the field: send keeps it, search lowers it.
    static func keepsKeyboard(after verb: Verb) -> Bool {
        verb == .send
    }

    private var hasWords: Bool {
        Self.hasWords(text)
    }

    var body: some View {
        HStack(spacing: RDimension.space0) {
            if let opens {
                // O2 B, sessions: the pill is a button reading its words
                Button(action: opens) {
                    words(RColor.textPrimary)
                        .padding(.leading, Self.wordsInset)
                        .padding(.trailing, Self.wordsInset)
                        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
                        .contentShape(RShape.rect(Self.radius))
                }
                .rPress(kind: .dim, haptic: RHaptic.press)
                .transition(Self.wordsSwap)
            } else {
                HStack(spacing: Self.wellInset) {
                    ZStack(alignment: .leading) {
                        words(RColor.textPlaceholder)
                            .opacity(text.isEmpty ? 1 : 0)
                            .accessibilityHidden(true)
                        TextField("", text: $text)
                            .rText(.composerText)
                            .foregroundStyle(RColor.textPrimary)
                            .tint(RColor.accentDefault)
                            .lineLimit(1)
                            .focused($focused)
                            .submitLabel(verb == .send ? .send : .search)
                            .onSubmit(submit)
                            .accessibilityLabel(label ?? placeholder)
                            .accessibilityAddTraits(verb == .search ? .isSearchField : [])
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, Self.wordsInset)
                    wellButton
                        .padding(.trailing, Self.wellInset)
                }
                .transition(Self.wordsSwap)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .background(RColor.backgroundRaised, in: RShape.rect(Self.radius))
        // the composer's own resting stack, the one T1's pill wears (`v4ComposeSurface`)
        .rBoxShadows(RElevation.boxShadowComposerRest, radius: Self.radius)
        .overlay {
            // Increase Contrast: a 1 pt control ring, as the composer draws at rest
            if contrast == .increased {
                RShape.rect(Self.radius).strokeBorder(RColor.borderControl, lineWidth: RDimension.sizeBorderDefault)
            }
        }
        .contentShape(RShape.rect(Self.radius))
        // a tap anywhere on the pill raises the keyboard
        .onTapGesture {
            if let opens {
                opens()
            } else {
                focused = true
            }
        }
        .onChange(of: focused) { _, now in onFocus(now) }
        .onChange(of: lowerSignal) { _, _ in focused = false }
        // the page under the pill changed (O2 B): the keyboard never follows it to the next page
        .onChange(of: placeholder) { _, _ in focused = false }
        .onChange(of: opens == nil) { _, _ in focused = false }
    }

    /// The page's words in the pill, one line. A new line of words is a new view, so the old one leaves and the new
    /// one arrives (`wordsSwap`).
    private func words(_ color: Color) -> some View {
        Text(placeholder)
            .rText(.composerText)
            .foregroundStyle(color)
            .lineLimit(1)
            .id(placeholder)
            .transition(Self.wordsSwap)
    }

    /// O2 standard row 7: the old words leave in 140 ms, the new ones come in over 140 ms, 50 ms after. A fade
    /// both ways, so Reduce Motion has nothing to change.
    static var wordsSwap: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(RMotion.standard(RNumber.motionDurationFast).delay(RNumber.motionDurationFast + wordsLag)),
            removal: .opacity.animation(RMotion.standard(RNumber.motionDurationFast))
        )
    }

    private var wellButton: some View {
        RRetroWell(lit: hasWords, label: wellLabel, action: tapWell)
    }

    private var wellLabel: String {
        switch Self.wellTap(text: text, focused: focused) {
        case .submit: verb == .send ? "send" : "search"
        case .lower: "lower the keyboard"
        case .raise: "talk instead"
        }
    }

    private func tapWell() {
        switch Self.wellTap(text: text, focused: focused) {
        case .submit:
            submit()
        case .lower:
            focused = false
        case .raise:
            focused = true
            onMic()
        }
    }

    /// Return, or the lit well. With no words it lowers the keyboard and keeps what is there. Send empties the field
    /// in the same pass and keeps the keyboard; search keeps the question and lowers it.
    private func submit() {
        guard hasWords else {
            focused = false
            return
        }
        let words = text
        onSubmit(words)
        if Self.keepsKeyboard(after: verb) {
            text = ""
            focused = true
        } else {
            focused = false
        }
    }
}

/// The one field's well (O2 standard row 2, T1's well): 40 round, the mic on the underlay while the field is empty,
/// the lit send from the first word. One symbol whose glyph changes; the fills cross over on `snappy` (Reduce
/// Motion: the 140 ms fade). In the Retro Demo the session's pill wears the same well.
struct RRetroWell: View {
    /// Words in the field: the lit send. Otherwise the mic.
    let lit: Bool
    /// What VoiceOver calls it right now ("send", "talk instead").
    let label: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(RColor.backgroundUnderlay).opacity(lit ? 0 : 1)
                Circle().fill(RColor.accentDefault).opacity(lit ? 1 : 0)
                RSymbol(
                    name: lit ? "arrow.up" : "mic",
                    tint: lit ? RColor.textOnAccent : RColor.textPrimary,
                    weight: .semibold
                )
                .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: RRetroField.well, height: RRetroField.well)
            // a 40 well in a 44 target
            .contentShape(Circle().inset(by: (RRetroField.well - RDimension.sizeTouchTarget) / 2))
        }
        // E6: the send's one haptic is the line landing (the host's); the press is silent then
        .rPress(small: true, haptic: lit ? nil : RHaptic.press)
        .accessibilityLabel(label)
        .animation(RMotion.gated(RMotion.snappy, reduceMotion: reduceMotion), value: lit)
    }
}

#if DEBUG
struct RRetroFieldGallery: View {
    @State private var empty = ""
    @State private var typed = "slept badly again"

    var body: some View {
        VStack(spacing: RDimension.space6) {
            RRetroField(placeholder: "message retro…", text: $empty)
            RRetroField(placeholder: "message retro…", text: $typed)
            RRetroField(placeholder: "ask anything about yourself", text: $empty, verb: .search)
            RRetroField(placeholder: "new journal", text: $empty, opens: {})
        }
        .padding(RDimension.spaceScreenMargin)
        .background(RColor.backgroundCanvas)
    }
}

#Preview("retro field") { RRetroFieldGallery() }
#endif
