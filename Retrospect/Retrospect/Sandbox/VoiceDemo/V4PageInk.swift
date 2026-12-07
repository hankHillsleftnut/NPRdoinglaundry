//
//  V4PageInk.swift
//  Retro Demo (DEBUG only): S4 A (7 Dec, N7.2: "For the first one, we can do A. Like the new journal thing."). The
//  new journal opens blank but for a faint "say something, or start typing" on its first line, and the page itself
//  is where he writes. Each letter is on the page the frame he types it, light (0.55); a finished word inks in with
//  Retro's own bleed (F507: a hair of outline and softness that dries in 560 ms), so his words and Retro's are one
//  material. Send gathers the words into his bubble where they are. batch3-7dec/S4/NOTES §4 rules 1–21.
//
#if DEBUG
import SwiftUI

/// Which words of what he is writing are still wet and when each finished one inked. Pure, so tests pin it.
struct V4InkLedger: Equatable {
    /// One word with the space after it, and when it inked (nil: still wet).
    struct Word: Equatable {
        var text: String
        var inkedAt: TimeInterval?
    }

    private(set) var text = ""
    /// When each finished word inked, in order.
    private(set) var inked: [TimeInterval] = []

    init(_ text: String = "", at now: TimeInterval = 0) {
        take(text, at: now)
        // what was already there when the page opened is dry: ink it in the past, so nothing bleeds
        inked = inked.map { _ in -RInkBleed.window }
    }

    /// A word with the space, newline or punctuation that ends it ("I ", "chain. ", "today").
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var inSpace = false
        for character in text {
            if character.isWhitespace {
                inSpace = true
                current.append(character)
            } else {
                if inSpace, !current.isEmpty {
                    out.append(current)
                    current = ""
                }
                inSpace = false
                current.append(character)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Rule 10: a word is finished once a space or punctuation follows it.
    static func finished(_ token: String) -> Bool {
        guard let last = token.last else { return false }
        return last.isWhitespace || ".,!?;:…".contains(last)
    }

    /// The text became `new` at `now`. Words that didn't change keep their ink; a changed word (a revision, a
    /// backspace into it) is wet again; newly finished words ink from now, 40 ms apart when several finish at once
    /// (rule 11: a paste or a dictation burst is never one block).
    mutating func take(_ new: String, at now: TimeInterval) {
        let old = Self.tokens(text)
        let tokens = Self.tokens(new)
        let done = tokens.prefix { Self.finished($0) }.count
        var keep = 0
        while keep < min(inked.count, old.count, tokens.count),
              old[keep].trimmingCharacters(in: .whitespacesAndNewlines) == tokens[keep].trimmingCharacters(in: .whitespacesAndNewlines),
              Self.finished(tokens[keep]) {
            keep += 1
        }
        inked = Array(inked.prefix(keep))
        var at = now
        while inked.count < done {
            inked.append(at)
            at += V4Look.inkStep
        }
        text = new
    }

    /// Rule 10: a 450 ms pause finishes the last word too.
    mutating func finishAll(at now: TimeInterval) {
        let count = Self.tokens(text).count
        var at = now
        while inked.count < count {
            inked.append(at)
            at += V4Look.inkStep
        }
    }

    var words: [Word] {
        Self.tokens(text).enumerated().map { index, token in
            Word(text: token, inkedAt: index < inked.count ? inked[index] : nil)
        }
    }

    /// Something is still wet or drying at `now` (the page redraws only then, or for the caret).
    func moving(at now: TimeInterval) -> Bool {
        inked.count < Self.tokens(text).count || (inked.last.map { now - $0 < RInkBleed.window } ?? false)
    }
}

/// One word's state for the renderer: wet (nil) or inked at a moment.
struct V4InkWord: TextAttribute, Equatable {
    var inkedAt: TimeInterval?
}

/// Draws his words: wet ones light, inked ones bleeding in and drying (rule 10), and the caret after the last letter.
struct V4HisInk: TextRenderer {
    var now: TimeInterval
    var caret: Bool
    /// The last keystroke: the caret holds still while he types and blinks once he stops.
    var lastKey: TimeInterval
    var caretColor: Color
    var reduceMotion = false

    /// The look of a word `elapsed` seconds after it inked. Pure, so tests pin it.
    static func look(elapsed: TimeInterval?, reduceMotion: Bool) -> RInkBleed.Look {
        guard let elapsed else { return RInkBleed.Look(opacity: V4Look.wet, stroke: 0, blur: 0) }
        guard !reduceMotion else { return RInkBleed.Look(opacity: 1, stroke: 0, blur: 0) }
        let rise = min(1, max(0, elapsed / V4Look.inkRise))
        let bleed = RInkBleed.look(at: CGFloat(elapsed / RInkBleed.duration))
        return RInkBleed.Look(opacity: V4Look.wet + (1 - V4Look.wet) * rise, stroke: bleed.stroke, blur: bleed.blur)
    }

    private static let directions: [CGSize] = (0 ..< 8).map { step in
        let angle = Double(step) * .pi / 4
        return CGSize(width: cos(angle), height: sin(angle))
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var end: CGRect?
        for line in layout {
            for run in line {
                let word = run[V4InkWord.self]
                let look = Self.look(elapsed: word.flatMap { $0.inkedAt.map { now - $0 } }, reduceMotion: reduceMotion)
                Self.draw(run, look, in: context)
                end = run.typographicBounds.rect
            }
            if end == nil { end = line.typographicBounds.rect }
        }
        guard caret, let end else { return }
        // the system caret: steady while typing, then on half a second and off half a second
        let idle = now - lastKey
        let on = idle < V4Look.caretBlink || Int((idle - V4Look.caretBlink) / V4Look.caretBlink).isMultiple(of: 2)
        guard on else { return }
        let bar = CGRect(x: end.maxX, y: end.minY, width: V4Look.caretWidth, height: end.height)
        context.fill(Path(roundedRect: bar, cornerRadius: V4Look.caretWidth / 2), with: .color(caretColor))
    }

    private static func draw(_ run: Text.Layout.Run, _ look: RInkBleed.Look, in context: GraphicsContext) {
        var wet = context
        wet.opacity = look.opacity
        guard look.stroke > 0 || look.blur > 0 else {
            wet.draw(run)
            return
        }
        if look.blur > RDimension.sizeBorderHairline / 10 {
            wet.addFilter(.blur(radius: look.blur))
        }
        let reach = look.stroke / 2
        wet.drawLayer { layer in
            if reach > 0 {
                var outline = layer
                outline.opacity = Double(look.stroke / RInkBleed.stroke)
                for direction in directions {
                    var copy = outline
                    copy.translateBy(x: direction.width * reach, y: direction.height * reach)
                    copy.draw(run)
                }
            }
            layer.draw(run)
        }
    }
}

/// His words on the page: SF 17 on the bubble's measure (so the gather never rewraps), each word wet or inking.
struct V4PageWords: View {
    let ledger: V4InkLedger
    var caret = false
    var lastKey: TimeInterval = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !caret && !ledger.moving(at: Date().timeIntervalSinceReferenceDate))) { context in
            words
                .font(.body)
                .lineSpacing(3)
                .tracking(-0.2)
                .foregroundStyle(V4Look.text)
                .fixedSize(horizontal: false, vertical: true)
                .textRenderer(V4HisInk(now: context.date.timeIntervalSinceReferenceDate, caret: caret, lastKey: lastKey,
                                       caretColor: V4Look.accent, reduceMotion: reduceMotion))
        }
        // the same measure and the same top as the bubble it becomes (rules 7 and 16: the gather never moves up or down)
        .frame(maxWidth: V4Look.wordsMeasure, alignment: .leading)
        .padding(.vertical, V4Look.item)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(ledger.text)
    }

    private var words: Text {
        let pieces = ledger.words
        // an empty page still lays out one line, so the caret has somewhere to stand
        guard !pieces.isEmpty else { return Text(verbatim: "\u{200B}").customAttribute(V4InkWord(inkedAt: nil)) }
        return pieces.reduce(Text(verbatim: "")) { text, word in
            text + Text(verbatim: word.text).customAttribute(V4InkWord(inkedAt: word.inkedAt))
        }
    }
}

/// Rules 2–6: the one faint line on the blank page, on its first line, in Retro's serif.
struct V4Invitation: View {
    /// rest, focused (dimmed and a line down), or gone.
    enum State: Equatable { case rest, focused, gone }

    let state: State
    let shown: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text("say something, or start typing")
            .font(V4Look.serif(17))
            .foregroundStyle(V4Look.text)
            .opacity((scheme == .dark ? V4Look.inviteDark : V4Look.inviteLight) * (state == .focused ? V4Look.inviteFocus : 1) * (shown && state != .gone ? 1 : 0))
            .offset(y: Self.offset(state: state, shown: shown))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    /// Where it sits: rising 6 into place as it arrives, a line down once he focuses, drifting 6 down as it goes.
    static func offset(state: State, shown: Bool) -> CGFloat {
        let line = state == .rest ? 0 : V4Look.wordsLine
        if !shown { return line + V4Look.inviteRise }
        return state == .gone ? line + V4Look.inviteRise : line
    }
}

/// His words once sent (rule 16): the wash forms round them where they were written, then the bubble goes right.
/// `washed` and `slid` are the two beats; before both it is the page's words, after both it is `V4HisWords`.
struct V4GatheredWords: View {
    let text: String
    let washed: Bool
    let slid: Bool

    var body: some View {
        Text(text.isEmpty ? " " : text)
            .font(.body)
            .lineSpacing(3)
            .tracking(-0.2)
            .foregroundStyle(V4Look.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, V4Look.item)
            .padding(.horizontal, V4Look.tileInset)
            .background(V4Look.underlay.opacity(washed ? 1 : 0), in: RShape.rect(V4Look.bubbleRadius))
            .overlay(RShape.rect(V4Look.bubbleRadius).stroke(V4Look.strokeOuter.opacity(washed ? 1 : 0), lineWidth: RDimension.sizeBorderHairline))
            // the bubble's measure in both beats, so the words wrap the same on the page and in the bubble
            .frame(maxWidth: V4Look.bubbleMeasure, alignment: slid ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: slid ? .trailing : .leading)
            // on the page the words stand on the gutter; the bubble's own inset is outside it until it slides
            .padding(.leading, slid ? RDimension.space0 : -V4Look.tileInset)
            .padding(.trailing, slid ? RDimension.space0 : V4Look.tileInset)
    }
}
#endif
