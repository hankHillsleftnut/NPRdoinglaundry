//
//  RTypingPrompt.swift
//  F345 (founder, 16 Nov: "instead of it saying message retro ... start journaling here ... it types itself out ... a
//  writing indicator kind of like deletes all the text ... and then it like writes again ... an animation that runs
//  that kind of encourages the user to type"): a field's placeholder that writes itself. It types a prompt letter by
//  letter behind a caret, holds it, deletes it back, and types the next, looping slowly. It is a placeholder: it
//  shows only while the field is empty and not focused, and its owner stops showing it the instant the field is
//  focused. Where it is in the loop is a pure function of the time since it started (`RTypingPrompt.frame`).
//  F350 (founder, on the phone: "needs to feel smoother, but I like it"):
//  - letters land at an even pace with a slight, natural variance (the same every time: no randomness at run time);
//  - each letter fades in as it lands, and fades out as it is deleted, so nothing pops;
//  - deleting is quicker than typing and eased (it starts gently, runs, and lands gently);
//  - the caret's blink is a smooth pulse, never an on-off switch, and it is steady while letters move;
//  - the line keeps its height and baseline whatever is showing, even nothing;
//  - it is drawn on the display's own clock (120 Hz on ProMotion), and only the one line of text changes.
//  Reduce Motion: no typing and no caret; the whole prompts take turns with a short cross-fade.
//
import SwiftUI

enum RTypingPrompt {
    /// One letter typed, on average; the whole delete takes this much per letter (quicker than typing).
    static let typeStep = RNumber.motionStagger
    static let deleteStep = RNumber.motionStagger / 2
    /// How far a letter's own beat strays from the average, as a share of it: a person's uneven hands, slightly.
    static let variance = 0.3 // literal-ok: up to 30% early or late
    /// The caret's pulse while nothing is being typed, one full breath.
    static let blink = RNumber.motionDurationTyping
    /// A whole prompt rests for three breaths of the caret to be read, and the empty field for one before the next:
    /// whole breaths, so the caret is full again exactly as letters start to move.
    static let hold = blink * 3
    static let rest = blink

    /// What the field shows at one moment.
    struct Frame: Equatable {
        /// The letters showing; the last one may still be arriving or leaving.
        var text: String
        /// The last letter's opacity, 0...1 (1 once it has landed).
        var last: Double
        /// The caret's opacity, 0...1.
        var caret: Double
        /// Which prompt this is.
        var index: Int
    }

    /// The beat of letter `index`, as a share of the average: between `1 - variance` and `1 + variance`, the same
    /// for the same place in the same prompt every time, and a little longer after a space (a breath between words).
    static func beat(_ index: Int, in prompt: String) -> Double {
        // a small fixed hash of the place: no run-time randomness, so the loop is the same on every frame and device
        let seed = (index &* 73 &+ prompt.count &* 31) % 17 // literal-ok: a spread of 17 steps
        let sway = (Double(seed) / 8 - 1) * variance // literal-ok: -1...1 over the spread
        let letters = Array(prompt)
        let afterSpace = index > 0 && index <= letters.count && letters[index - 1] == " "
        return 1 + sway + (afterSpace ? variance / 2 : 0)
    }

    /// When each letter of `prompt` has landed, in seconds from the prompt's start.
    static func landings(_ prompt: String) -> [Double] {
        var time = 0.0
        return (0 ..< prompt.count).map { index in
            time += typeStep * beat(index, in: prompt)
            return time
        }
    }

    static func typing(_ prompt: String) -> Double {
        landings(prompt).last ?? 0
    }

    static func deleting(_ prompt: String) -> Double {
        Double(prompt.count) * deleteStep
    }

    /// How long one prompt's whole turn takes: typed, held, deleted, then the empty rest.
    static func turn(_ prompt: String) -> Double {
        typing(prompt) + hold + deleting(prompt) + rest
    }

    /// An ease in and out, 0...1 (smoothstep): gentle at both ends.
    static func ease(_ share: Double) -> Double {
        let x = min(max(share, 0), 1)
        return x * x * (3 - 2 * x) // literal-ok: smoothstep
    }

    /// The caret's pulse `time` seconds into a rest: full, down to a third, and back, smoothly.
    static func pulse(_ time: Double) -> Double {
        let low = 1.0 / 3 // literal-ok: never quite gone, so it does not flicker
        return low + (1 - low) * (0.5 + 0.5 * cos(2 * .pi * time / blink)) // literal-ok: a cosine breath
    }

    /// Where the loop is `elapsed` seconds after it started.
    static func frame(at elapsed: Double, prompts: [String]) -> Frame {
        let prompts = prompts.filter { !$0.isEmpty }
        guard !prompts.isEmpty else { return Frame(text: "", last: 1, caret: 0, index: 0) }
        let total = prompts.reduce(0) { $0 + turn($1) }
        var time = max(elapsed, 0).truncatingRemainder(dividingBy: total)
        for (index, prompt) in prompts.enumerated() {
            let length = turn(prompt)
            guard time >= length else {
                return frame(in: prompt, at: time, index: index)
            }
            time -= length
        }
        return Frame(text: "", last: 1, caret: 1, index: 0)
    }

    private static func frame(in prompt: String, at time: Double, index: Int) -> Frame {
        let landings = landings(prompt)
        let typed = landings.last ?? 0
        let deleted = deleting(prompt)
        if time < typed {
            // the letter arriving now fades in across its own beat
            let landed = landings.firstIndex { $0 > time } ?? landings.count - 1
            let from = landed > 0 ? landings[landed - 1] : 0
            let share = (time - from) / max(landings[landed] - from, .ulpOfOne)
            return Frame(text: String(prompt.prefix(landed + 1)), last: ease(share), caret: 1, index: index)
        }
        if time < typed + hold {
            return Frame(text: prompt, last: 1, caret: pulse(time - typed), index: index)
        }
        if time < typed + hold + deleted {
            // eased: the letters go slowly, then quickly, then the last few slowly
            let gone = ease((time - typed - hold) / deleted) * Double(prompt.count)
            let whole = Int(gone)
            let left = prompt.count - whole
            return Frame(text: String(prompt.prefix(left)), last: 1 - (gone - Double(whole)), caret: 1, index: index)
        }
        return Frame(text: "", last: 1, caret: pulse(time - typed - hold - deleted), index: index)
    }

    /// A18: the line's clock runs only while its page is on screen and the app is in front.
    static func runs(onScreen: Bool, active: Bool) -> Bool {
        onScreen && active
    }

    /// Reduce Motion: which whole prompt shows `elapsed` seconds in (each rests for a while, then the next).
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
    /// A18: the line is drawn only while someone can see it.
    @Environment(\.rTypingPromptsRun) private var onScreen
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if reduceMotion {
            TimelineView(.periodic(from: started, by: RTypingPrompt.hold * 2)) { context in
                let words = RTypingPrompt.still(at: context.date.timeIntervalSince(started), prompts: prompts)
                Text(words)
                    .rText(style)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .id(words)
                    .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationSlow)))
            }
        } else {
            // the display's own clock: 120 Hz on ProMotion. Only this one line is redrawn. A18: the clock stops while
            // the line is out of sight (another tab is up, or the app is not in front): left running, it kept the
            // display at 120 Hz and redrew a line nobody could see, for as long as the app was open. Where it is in
            // the loop is a function of the time, so it comes back in step.
            TimelineView(.animation(paused: !RTypingPrompt.runs(onScreen: onScreen, active: scenePhase == .active))) { context in
                line(RTypingPrompt.frame(at: context.date.timeIntervalSince(started), prompts: prompts))
            }
        }
    }

    /// One frame of the line. An unseen full-height letter keeps the line's height and baseline whatever shows
    /// (even nothing), so nothing in the field moves as letters come and go.
    private func line(_ frame: RTypingPrompt.Frame) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RDimension.sizeBorderDefault) {
            ZStack(alignment: .leading) {
                // one line at its own width, then given no width: left to wrap in a zero-wide frame it stood five
                // lines tall (one letter a line), which made the field three lines high with the caret above the words
                Text(verbatim: "start")
                    .rText(style)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .frame(width: RDimension.space0, alignment: .leading)
                words(frame)
                    .rText(style)
                    .lineLimit(1)
                    .fixedSize()
            }
            RShape.pill
                .fill(color)
                .frame(width: RDimension.sizeBorderRing, height: style.size)
                .opacity(frame.caret)
                // on the baseline row, the caret sits down to the letters' feet
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - style.size / 6 } // literal-ok: the descender's share
        }
    }

    /// The letters, the last one at its own opacity (arriving or leaving).
    private func words(_ frame: RTypingPrompt.Frame) -> Text {
        guard let last = frame.text.last else { return Text(verbatim: "") }
        return Text(verbatim: String(frame.text.dropLast())).foregroundStyle(color)
            + Text(verbatim: String(last)).foregroundStyle(color.opacity(frame.last))
    }
}

extension EnvironmentValues {
    /// A18: false while the page a self-writing placeholder is on is out of sight (the shell says so for a tab that
    /// isn't up), so its clock stops. True anywhere else.
    @Entry var rTypingPromptsRun = true
}
