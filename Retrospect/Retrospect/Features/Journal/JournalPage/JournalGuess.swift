//
//  JournalGuess.swift
//  O1 (`-DemoGuess today|A|B`): the guess in the journal's thread. Today: the dashed RGuessCard, exactly as before.
//  A / B: the one shared card (RGuessOne). Its source line ("from 2 things") waits behind "a guess", which opens
//  why once there is somewhere to open it; until then the kept card still says where it came from.
//
import SwiftUI

/// O1 A / B: what happened to the journal's guesses on this visit, so a card that folded shut or was thrown is
/// off the page with its row's gap, and a guess already declined when the page opened never shows (an answered
/// guess arrives answered; nothing replays). Today's dimmed card stays, as before.
struct JournalGuessVisit: Equatable {
    /// Answered while the page was up: these may still be on their way off it.
    var answeredHere: Set<String> = []
    /// Their card has left the page.
    var left: Set<String> = []

    func gone(_ item: JournalViewModel.Item, look: RGuessLook = .current) -> Bool {
        guard look.isOne, case let .guess(guess) = item else { return false }
        return left.contains(guess.id) || (guess.status == .declined && !answeredHere.contains(guess.id))
    }

    /// The row holds the one shared card, so it leaves the way that card does.
    static func holdsOne(_ item: JournalViewModel.Item, look: RGuessLook = .current) -> Bool {
        guard look.isOne, case .guess = item else { return false }
        return true
    }
}

struct JournalGuess: View {
    let guess: Flows.Journal.Guess
    let model: JournalViewModel
    @Binding var visit: JournalGuessVisit

    var body: some View {
        if RGuessLook.current.isOne {
            RGuessOne(
                look: .current,
                question: guess.question,
                kept: "kept · \(JournalViewModel.sourceLine(count: guess.restsOn.count))",
                phase: JournalViewModel.phase(guess),
                answer: { verdict in
                    visit.answeredHere.insert(guess.id)
                    await model.answer(guess, verdict)
                    return model.answerFailure == nil
                },
                leave: { visit.left.insert(guess.id) }
            )
            .accessibilityIdentifier("journal.guess")
        } else {
            RGuessCard(
                question: guess.question,
                from: JournalViewModel.sourceLine(count: guess.restsOn.count),
                sureness: guess.framework.name,
                phase: JournalViewModel.phase(guess),
                answer: { verdict in await model.answer(guess, verdict) }
            )
            .accessibilityIdentifier("journal.guess")
        }
    }
}
