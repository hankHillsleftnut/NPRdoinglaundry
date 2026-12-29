//
//  GoalGuessOne.swift
//  O1 A / B (`-DemoGuess A|B`): the one shared guess card (RGuessOne) on the goals tab and on a goal's page, in
//  place of the grey GoalGuessCard. The goals models take a guess away the moment it is answered, so this holds
//  the answered guess for the visit: a "yes" stays on the page as its "kept" card, and a "not quite" stays just
//  long enough to fold shut (A) or be thrown (B), then is gone and the rows below have closed up.
//
import SwiftUI

struct GoalGuessOne: View {
    /// The guess the model offers now; nil once it has been answered.
    let guess: GoalGuess?
    /// What the card says once kept: "kept · added to your goals".
    let kept: String
    /// Sends the answer to the model.
    let send: (_ guess: GoalGuess, _ accepted: Bool) async -> Void

    /// The guess answered on this visit, and whether its card has left the page.
    struct Answered: Equatable {
        let guess: GoalGuess
        let accepted: Bool
        var left = false
    }

    @State private var answered: Answered?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(guess: GoalGuess?, kept: String, send: @escaping (_ guess: GoalGuess, _ accepted: Bool) async -> Void) {
        self.guess = guess
        self.kept = kept
        self.send = send
    }

    /// The guess to draw and its answer, if it has one: the one answered on this visit until the model offers a
    /// different one; nothing once its card has left.
    static func shown(guess: GoalGuess?, answered: Answered?) -> (guess: GoalGuess, answered: Answered?)? {
        if let answered, guess == nil || guess?.id == answered.guess.id {
            if answered.left {
                return nil
            }
            return (guess: answered.guess, answered: answered)
        }
        guard let guess else { return nil }
        return (guess: guess, answered: nil)
    }

    static func phase(_ answered: Answered?) -> RGuessCard.Phase {
        guard let answered else { return .offered }
        return answered.accepted ? .confirmed : .declined
    }

    var body: some View {
        if let shown = Self.shown(guess: guess, answered: answered) {
            RGuessOne(
                look: .current,
                question: shown.guess.question,
                kept: kept,
                phase: Self.phase(shown.answered),
                answer: { verdict in
                    // the card answers at once; the model follows
                    answered = Answered(guess: shown.guess, accepted: verdict == .yes)
                    await send(shown.guess, verdict == .yes)
                    return true
                },
                leave: { answered?.left = true }
            )
            // a new guess is a new card
            .id(shown.guess.id)
            // O1 A: folds shut; B: thrown, over the rows below
            .transition(RGuessOne.leaving(look: .current, reduceMotion: reduceMotion))
            .zIndex(1)
        }
    }
}
