//
//  SaySomethingModel.swift
//  "what's going on?" (contract 00 §5c): the state behind the sheet. One line of words, an optional pick of what
//  it is about, and a send. The words stay until the server has them: closing the sheet keeps them, a failed send
//  keeps them, and trying again sends the same note under the same id. Nothing here touches a view or a network:
//  it talks only to `Flows.NoteSending`.
//
import Foundation
import Observation

@MainActor @Observable
final class SaySomethingModel {
    enum Phase: Equatable {
        case editing
        case sending
        /// The phone had no connection: nothing left it. The same button tries again.
        case offline
        /// It did not go. The same button tries again, with the same id.
        case failed
    }

    /// When the count starts to show: the last tenth before the limit.
    static let countShowsFrom = Flows.Note.mostWords - Flows.Note.mostWords / 10

    var words = "" {
        didSet {
            if words != oldValue {
                edited()
            }
        }
    }

    var about: Flows.Note.About? {
        didSet {
            if about != oldValue {
                edited()
            }
        }
    }

    private(set) var phase: Phase = .editing
    /// The page the note will name; nil until it has been read.
    private(set) var origin: Platform.Diagnostics.Screen?
    private(set) var isOnline = true

    /// This note's id. It changes only when the note does: after it is sent, or when the words of a try that
    /// failed are changed (other words under the same id would be refused as a different note).
    private(set) var noteID = UUID()
    /// What the last try that did not go carried.
    private var tried: Flows.Note?

    private let sender: any Flows.NoteSending
    private let done: () -> Void

    /// `done` runs each time a note has been sent.
    init(sender: any Flows.NoteSending, done: @escaping () -> Void = {}) {
        self.sender = sender
        self.done = done
    }

    /// The trimmed words' length, as the door counts it.
    var length: Int {
        Flows.Note.length(of: words)
    }

    var isEmpty: Bool {
        length == 0
    }

    var isOver: Bool {
        length > Flows.Note.mostWords
    }

    /// The count shows near the limit and past it, never before.
    var showsCount: Bool {
        length >= Self.countShowsFrom
    }

    var canSend: Bool {
        !isEmpty && !isOver && phase != .sending
    }

    /// The sheet came up: where the person came from and whether the phone is online are read again.
    func opened() async {
        origin = await sender.origin()
        isOnline = await sender.isOnline
        await sender.opened()
    }

    func send() async {
        guard canSend else { return }
        phase = .sending
        var note = Flows.Note(id: noteID, words: Flows.Note.trimmed(words), about: about, screen: origin)
        if let tried, tried.words != note.words || tried.about != note.about {
            // A different note than the one that failed: it gets an id of its own.
            noteID = UUID()
            note = Flows.Note(id: noteID, words: note.words, about: note.about, screen: note.screen)
        }
        switch await sender.send(note) {
        case .sent:
            reset()
            done()
        case .offline:
            tried = note
            isOnline = false
            phase = .offline
        case .failed:
            tried = note
            phase = .failed
        case .taken:
            // The server holds this id with other words: the next press is a new note.
            noteID = UUID()
            tried = nil
            phase = .failed
        }
    }

    /// Sent: the next time the sheet opens it is empty, and the next note is a new one.
    private func reset() {
        tried = nil
        noteID = UUID()
        phase = .editing
        words = ""
        about = nil
    }

    /// The person changed something after a try that did not go: the reason under the button has done its job.
    private func edited() {
        if phase == .failed || phase == .offline {
            phase = .editing
        }
    }
}

/// Every word the feature shows, in one place: plain, lowercase, no em dashes (a test holds it to that).
enum SaySomethingCopy {
    static let title = "what's going on?"
    static let lead = "a line is plenty. it goes to the people who make retro."
    static let prompt = "say it how you'd say it"
    static let aboutLabel = "it's about (optional)"
    static let send = "send"
    static let empty = "write a few words first"
    static let over = "that's over 1,000 characters. trim it a little."
    static let failed = "couldn't send it. your words are still here. try again."
    static let offlineFailed = "you're offline. your words are still here. try again when you're back."
    static let offline = "you're offline. your words stay here until you send them."
    static let sent = "sent. thank you."
    static let rowTitle = "what's going on?"
    static let rowSubline = "write us a line: a problem, an idea, something you love"

    static func title(for about: Flows.Note.About) -> String {
        switch about {
        case .problem: "a problem"
        case .idea: "an idea"
        case .love: "something you love"
        }
    }

    /// "1,012 of 1,000".
    static func count(_ length: Int) -> String {
        "\(length.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))) of 1,000"
    }

    /// What goes with the words, said in the sheet.
    static func goesWith(_ page: Platform.Diagnostics.Screen?) -> String {
        guard let page else { return "only your words are sent." }
        return "sent with your words: the page you came from (\(name(of: page))). nothing else."
    }

    /// A page's plain name, for the line above. Old screens are "the app".
    static func name(of page: Platform.Diagnostics.Screen) -> String {
        names[page] ?? "the app"
    }

    private static let names: [Platform.Diagnostics.Screen: String] = [
        .signIn: "sign in", .inviteGate: "the invite page", .waitlist: "the waitlist", .youreIn: "you're in",
        .updateRequired: "the update page", .journal: "the journal", .brief: "the brief", .entries: "your entries",
        .entry: "an entry", .settings: "settings", .firstRun: "getting started", .firstEpisode: "your first episode",
        .podcasts: "podcasts", .goals: "goals", .you: "you",
        .firstRunQuestions: "the first questions", .firstRunPrivacy: "the privacy page", .firstRunConnect: "connecting your accounts",
        .firstRunQuestionsRest: "the rest of the questions", .firstRunGettingReady: "getting ready",
        .firstRunTease: "your first episode's preview", .firstRunPaywall: "the plans page",
    ]
}
