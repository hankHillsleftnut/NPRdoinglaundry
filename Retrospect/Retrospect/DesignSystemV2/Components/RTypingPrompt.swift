//
//  RTypingPrompt.swift
//  F345 (founder, 16 Nov: "instead of it saying message retro ... start journaling here ... it types itself out ... a
//  writing indicator kind of like deletes all the text ... and then it like writes again ... an animation that runs
//  that kind of encourages the user to type"): a field's placeholder that writes itself. It types a prompt letter by
//  letter behind a caret, holds it, deletes it back, and types the next, looping slowly. It is a placeholder: it
//  shows only while the field is empty and not focused, and its owner stops showing it the instant the field is
//  focused. Where it is in the loop is a pure function of the time since it started (`RTypingPrompt.frame`).
//  Reduce Motion: no typing and no caret; the whole prompts take turns with a short cross-fade.
//
import SwiftUI

enum RTypingPrompt {
    /// One letter typed, and one deleted (deleting is quicker, as a person holds the key).
    static let typeStep = RNumber.motionStagger
    static let deleteStep = RNumber.motionStagger / 2
    /// A whole prompt rests this long to be read; the empty field rests this long before the next.
    static let hold = RNumber.motionDurationReveal * 2
    static let rest = RNumber.motionDurationSlow * 2
    /// The caret's blink while nothing is being typed.
    static let blink = RNumber.motionDurationTyping

    /// What the field shows at one moment.
    struct Frame: Equatable {
        /// The letters showing.
        var text: String
        /// The caret shows (always while letters come and go; blinking while the prompt rests).
        var caret: Bool
        /// Which prompt this is.
        var index: Int
    }

    /// How long one prompt's whole turn takes: typed, held, deleted, then the empty rest.
    static func turn(_ prompt: String) -> Double {
        let letters = Double(prompt.count)
        return letters * typeStep + hold + letters * deleteStep + rest
    }

    /// Where the loop is `elapsed` seconds after it started.
    static func frame(at elapsed: Double, prompts: [String]) -> Frame {
        let prompts = prompts.filter { !$0.isEmpty }
        guard !prompts.isEmpty else { return Frame(text: "", caret: false, index: 0) }
        let total = prompts.reduce(0) { $0 + turn($1) }
        var time = max(elapsed, 0).truncatingRemainder(dividingBy: total)
        for (index, prompt) in prompts.enumerated() {
            let length = turn(prompt)
            guard time >= length else {
                return frame(in: prompt, at: time, index: index)
            }
            time -= length
        }
        return Frame(text: "", caret: true, index: 0)
    }

    private static func frame(in prompt: String, at time: Double, index: Int) -> Frame {
        let letters = prompt.count
        let typed = Double(letters) * typeStep
        let deleted = Double(letters) * deleteStep
        if time < typed {
            return Frame(text: String(prompt.prefix(Int(time / typeStep) + 1)), caret: true, index: index)
        }
        if time < typed + hold {
            // the caret blinks while the whole prompt rests
            let blinks = Int((time - typed) / (blink / 2))
            return Frame(text: prompt, caret: blinks.isMultiple(of: 2), index: index)
        }
        if time < typed + hold + deleted {
            let gone = Int((time - typed - hold) / deleteStep) + 1
            return Frame(text: String(prompt.prefix(max(letters - gone, 0))), caret: true, index: index)
        }
        return Frame(text: "", caret: true, index: index)
    }

    /// Reduce Motion: which whole prompt shows `elapsed` seconds in (each rests for `hold`, then the next).
    static func still(at elapsed: Double, prompts: [String]) -> String {
        let prompts = prompts.filter { !$0.isEmpty }
        guard !prompts.isEmpty else { return "" }
        return prompts[Int(max(elapsed, 0) / (hold * 2)) % prompts.count]
    }
}

/// The self-writing placeholder, drawn as the field's placeholder is: the same style and colour, with a caret.
struct RTypingPromptText: View {
    let prompts: [String]
    let style: RTextStyle
    let color: Color
    @State private var started = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            TimelineView(.periodic(from: started, by: RTypingPrompt.hold * 2)) { context in
                let words = RTypingPrompt.still(at: context.date.timeIntervalSince(started), prompts: prompts)
                Text(words)
                    .rText(style)
                    .foregroundStyle(color)
                    .id(words)
                    .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationSlow)))
            }
        } else {
            TimelineView(.periodic(from: started, by: RTypingPrompt.deleteStep)) { context in
                let frame = RTypingPrompt.frame(at: context.date.timeIntervalSince(started), prompts: prompts)
                HStack(alignment: .center, spacing: RDimension.sizeBorderDefault) {
                    Text(frame.text)
                        .rText(style)
                        .foregroundStyle(color)
                        .lineLimit(1)
                    RShape.pill
                        .fill(color)
                        .frame(width: RDimension.sizeBorderRing, height: style.size)
                        .opacity(frame.caret ? 1 : 0)
                }
            }
        }
    }
}
