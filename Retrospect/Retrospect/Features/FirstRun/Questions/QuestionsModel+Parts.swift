//
//  QuestionsModel+Parts.swift
//  O.connect-mid (change 44, F150): connect sits in the middle of the questions (privacy sat there with it until
//  29 Dec, when the agreement moved before the first question: App Review 5.1.2(i)). A questions page
//  asks a part of them: the host shows the first half, then connect, then the rest. Only the rest's
//  last answer finishes the seam's questions. Back on the rest's first question leaves for connect. VoiceOver's
//  "step 4 of 5" counts over all of them, and each part has its own share of the first run's bar.
//
import Foundation

extension QuestionsModel {
    /// Which stretch of the first run's questions a page asks. The host shows the first part, then
    /// connect, then the rest; a page on its own (the launcher, previews) asks them all.
    enum Part: Equatable, Sendable {
        /// Every question.
        case whole
        /// The questions before connect. Answering them hands on without finishing the seam.
        case first
        /// The questions after connect. Answering them finishes the seam.
        case rest

        /// How many of `count` questions come before connect: half, rounded down (2 of 5).
        static func firstCount(of count: Int) -> Int {
            max(count, 0) / 2
        }

        /// This part's place in the `count` questions asked.
        func range(of count: Int) -> Range<Int> {
            let count = max(count, 0)
            switch self {
            case .whole: return 0 ..< count
            case .first: return 0 ..< Self.firstCount(of: count)
            case .rest: return Self.firstCount(of: count) ..< count
            }
        }

        /// Answering this part's last question finishes the seam's questions.
        var finishesSeam: Bool {
            self != .first
        }
    }

    /// The first part's share of the whole first run's bar: empty on the first question (F322: nothing is filled
    /// before the first answer), 26% on the second. Privacy, before them, leaves the bar empty, and connect takes it
    /// across the first checkpoint to 40% (`PrivacyModel.progress`, `ConnectModel.progress`).
    static let firstProgress: ClosedRange<Double> = 0 ... 0.26
    /// The rest's share: from where connect left the bar to 55%, where getting ready takes over.
    static let restProgress: ClosedRange<Double> = 0.40 ... 0.55

    /// A part's share of the bar. Each starts where the page before it stopped, so the bar never steps back.
    static func flowProgress(for part: Part) -> ClosedRange<Double> {
        switch part {
        case .whole: flowProgress
        case .first: firstProgress
        case .rest: restProgress
        }
    }

    /// The questions asked split around connect.
    static func parts(of questions: [Flows.FirstRunQuestion]) -> (first: [Flows.FirstRunQuestion], rest: [Flows.FirstRunQuestion]) {
        let all = asked(questions)
        return (Array(all[Part.first.range(of: all.count)]), Array(all[Part.rest.range(of: all.count)]))
    }
}

// MARK: - Where the page stands, and back

extension QuestionsModel {
    /// How many questions the whole first run asks.
    var total: Int {
        Self.asked(data.questions).count
    }

    /// How many questions come before this page's first.
    var offset: Int {
        part.range(of: total).lowerBound
    }

    /// Back to the previous question; its answer is kept and shown under it. On the page's first question, back
    /// leaves the page by the host's way back, when there is one (question 3, back to connect).
    func back() {
        guard index > 0 else {
            leaveBack()
            return
        }
        move(to: index - 1)
    }

    /// Whether back on the question on screen leaves the page (the voice's "go back" stops there).
    var backLeaves: Bool {
        index == 0 && onBack != nil
    }

    private func leaveBack() {
        guard let onBack, !isFinished else { return }
        isOnScreen = false
        stopVoice()
        stopHearing()
        onBack()
    }
}
