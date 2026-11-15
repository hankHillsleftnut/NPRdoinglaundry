//
//  SampleTranscript.swift
//  PS.sheet.a: the tease's words for the player sheet, word for word as Paper ON-11 draws them
//  (26PE-0 … 26PA-0), each with the second it starts at inside the 10-second tease (founder Q5 = B),
//  so the third line, the one Paper lights, is read from 0:04 to 0:07. Sample only: the live lines
//  come from the episode later (BE3.x.ep).
//
import Foundation

#if DEBUG
enum SampleTranscript {
    /// The id of the episode these lines belong to (`SamplePlayback.tease`).
    static let teaseID = "sample-tease"

    static let tease = Flows.Transcript(itemID: teaseID, lines: [
        .init(id: 0, text: "This is the week you started, so it's a short one.", startSeconds: 0),
        .init(id: 1, text: "Here's the first thing I noticed. It's narrow, because it's day one.", startSeconds: 2),
        .init(
            id: 2,
            text: "You said Thursday's investor call matters. Your calendar agrees: three prep blocks, all before noon.",
            startSeconds: 4
        ),
        .init(id: 3, text: "You give your mornings to what you care about.", startSeconds: 7),
        .init(id: 4, text: "Next Sunday I'll have a whole week to go on.", startSeconds: 8.5),
    ])

    /// P.lyrics: a brief that reads like lyrics (Paper board 3, option B, whose first four lines these are),
    /// a line every few seconds and enough lines to scroll, so a strip shows several line changes. Invented
    /// sample lines, not anyone's words.
    static let lyricsID = "sample-lyrics"
    static let lyricsLines = [
        "Morning. Short one today.",
        "One thing moved: I think you're starting to look past San Francisco.",
        "You keep mentioning New York when you talk about creative people.",
        "If that's off, tell me.",
        "Your week was mostly calls, and the calls ran long.",
        "Tuesday's walk was the only stretch with nothing booked, and you wrote the most after it.",
        "Sleep was short on Wednesday and Thursday.",
        "Both days, your notes got shorter too.",
        "Nothing to fix. Just something I noticed.",
        "Tomorrow is lighter: two calls, both before lunch.",
        "Enjoy the morning.",
    ]
    static let lyricsStarts: [Double] = [0, 2.5, 6.5, 10, 12.5, 16, 20.5, 23.5, 26.5, 30, 33.5]

    static let lyrics = Flows.Transcript(
        itemID: lyricsID,
        lines: zip(lyricsLines, lyricsStarts).enumerated().map { index, pair in
            Flows.TranscriptLine(id: index, text: pair.0, startSeconds: pair.1)
        }
    )

    static let lyricsItem = Flows.PlaybackItem(
        id: lyricsID,
        kind: .brief,
        title: "today's brief",
        parts: [.init(id: 0, title: nil, text: lyricsLines.joined(separator: " "), startSeconds: 0)],
        durationSeconds: 36
    )
}
#endif
