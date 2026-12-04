//
//  RetroMemory.swift
//  Retro Demo (voice demo build only): everything Retro "knows" about the demo's made-up person, Maya.
//  Hardcoded, no backend. Dates are counted back from today, so the memory always reads as recent.
//  It matches the journal, goals and you samples (Priya, Sam, the canal, the Friday ship date, the half in March).
//
#if DEBUG
import Foundation

/// One remembered thing, with where it came from.
struct MemoryFact: Identifiable, Hashable, Sendable {
    enum Source: String, Sendable {
        case entry = "entry"
        case voice = "voice note"
        case calendar = "calendar"
        case health = "health"
        case pattern = "pattern"
        case goal = "goal"
    }

    let id: String
    /// Days before today (0 is today).
    let daysAgo: Int
    let source: Source
    /// What is known, in the third person ("she said...").
    let text: String
    /// Her own words, when there are any.
    var quote: String?
    /// Words that find it.
    let keys: [String]

    var date: Date {
        Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
    }

    /// "tue 2 dec"
    var dayLabel: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE d MMM"
        return formatter.string(from: date).lowercased()
    }

    /// The chip under the captions: "from your tue 2 dec entry".
    var chip: String {
        switch source {
        case .entry, .voice: "from your \(dayLabel) \(source.rawValue)"
        case .calendar: "your calendar, \(dayLabel)"
        case .health: "health, \(dayLabel)"
        case .pattern: "a pattern since \(dayLabel)"
        case .goal: "your goal, set \(dayLabel)"
        }
    }

    /// One line for the model: date, source, fact, her words.
    var line: String {
        var line = "[\(dayLabel), \(daysAgo == 0 ? "today" : daysAgo == 1 ? "yesterday" : "\(daysAgo) days ago"), \(source.rawValue)] \(text)"
        if let quote { line += " Her words: \"\(quote)\"" }
        return line
    }
}

enum RetroMemory {
    static let name = "Maya"

    // MARK: The fact bank

    static let facts: [MemoryFact] = [
        // work and the ship date
        .init(id: "ship-date", daysAgo: 11, source: .entry, text: "Her team set this Friday as the ship date for the first version of the clinic booking app she builds at Lumen, a nine-person startup.", quote: "notes from the planning call: ship the first version friday", keys: ["ship", "friday", "launch", "version", "deadline", "work", "lumen", "app"]),
        .init(id: "planning-call", daysAgo: 1, source: .calendar, text: "The planning call moved to 10 am. It ran over by an hour.", keys: ["planning", "call", "meeting", "standup", "10"]),
        .init(id: "sync-bug", daysAgo: 9, source: .entry, text: "She fixed the sync bug that had blocked her for about three weeks.", quote: "finally fixed the sync bug", keys: ["bug", "sync", "fixed", "work", "code", "win"]),
        .init(id: "demo-head", daysAgo: 2, source: .voice, text: "She said she could not stop rehearsing the Friday demo in her head.", quote: "can't stop running through the friday demo in my head.", keys: ["demo", "friday", "anxious", "worry", "head", "stress", "nervous"]),
        .init(id: "sam-call", daysAgo: 4, source: .entry, text: "Good call with Sam, her cofounder, about the launch plan.", quote: "good call with sam about the launch plan", keys: ["sam", "launch", "plan", "cofounder", "call"]),
        .init(id: "meetings", daysAgo: 3, source: .entry, text: "A day of too many meetings and no real work. The standup ran long again.", quote: "too many meetings, no real work", keys: ["meetings", "standup", "work", "busy"]),
        .init(id: "laptop", daysAgo: 6, source: .entry, text: "Long entry: lunch at the desk again, read the same spec paragraph three times, walked by the canal after work, rang her sister, then opened the laptop 'just to check one thing' and lost another hour. She wants to close the laptop at seven and mean it.", quote: "i think the pattern is that i don't stop when i'm tired, i stop when i'm empty, and those aren't the same", keys: ["laptop", "tired", "empty", "stop", "evening", "seven", "work", "late", "pattern", "rest"]),

        // Priya
        .init(id: "priya-coffee", daysAgo: 5, source: .entry, text: "Coffee with Priya, her close colleague and design lead. She came back lighter.", quote: "coffee with priya, felt lighter", keys: ["priya", "coffee", "friend", "colleague", "lighter"]),
        .init(id: "priya-demo", daysAgo: 8, source: .entry, text: "The internal demo with Priya went well.", quote: "the demo with priya went well", keys: ["priya", "demo", "went well", "win"]),
        .init(id: "priya-birthday", daysAgo: 13, source: .entry, text: "Priya's birthday dinner. She stayed out later than planned and slept badly after.", quote: "priya's birthday dinner. stayed out later than planned.", keys: ["priya", "birthday", "dinner", "late"]),

        // sleep
        .init(id: "short-nights", daysAgo: 0, source: .health, text: "She has slept under seven hours four nights running. The short nights started the week the ship date was set.", keys: ["sleep", "tired", "nights", "short", "rest", "bed"]),
        .init(id: "slept-8", daysAgo: 12, source: .entry, text: "She stopped work at 8 and slept very well.", quote: "stopped at 8, slept like a rock", keys: ["sleep", "stop", "evening", "8", "rock"]),
        .init(id: "bed-10", daysAgo: 21, source: .entry, text: "She went to bed at 10 and woke before the alarm wanting to run.", quote: "went to bed at 10 for once. woke up before the alarm and actually wanted to run.", keys: ["sleep", "bed", "run", "morning", "alarm"]),
        .init(id: "slept-badly", daysAgo: 3, source: .voice, text: "She slept badly; the deadline was in her head before she was awake.", quote: "slept badly again. the deadline is in my head before i'm awake.", keys: ["sleep", "deadline", "anxious", "morning", "worry"]),

        // running
        .init(id: "half-goal", daysAgo: 59, source: .voice, text: "She decided to run a half marathon in March.", quote: "i am going to run the half in march", keys: ["half", "marathon", "march", "run", "running", "race", "goal"]),
        .init(id: "long-run", daysAgo: 6, source: .entry, text: "Long run by the canal, 14 km, her longest yet. Her first 5k in September felt impossible.", quote: "long run by the canal this morning", keys: ["run", "running", "canal", "long", "14", "half", "km"]),
        .init(id: "saturdays", daysAgo: 6, source: .health, text: "She has run four of the last five Saturdays.", keys: ["run", "running", "saturday", "streak", "weekend"]),
        .init(id: "run-sleep", daysAgo: 30, source: .pattern, text: "She sleeps about 40 minutes longer on nights after she runs.", keys: ["run", "sleep", "running", "longer"]),

        // family
        .init(id: "sister-move", daysAgo: 40, source: .entry, text: "Her sister Leah is moving to Lisbon in January. Both October mentions of her sister were about the move.", keys: ["sister", "leah", "lisbon", "move", "family", "january"]),
        .init(id: "sister-call", daysAgo: 6, source: .entry, text: "She rang Leah on the walk home and they talked about nothing for twenty minutes, which felt exactly right.", quote: "we talked about nothing for twenty minutes, which was exactly right", keys: ["sister", "leah", "call", "family", "walk"]),
        .init(id: "mum", daysAgo: 4, source: .entry, text: "Called her mum on the way home.", quote: "called mum on the way home", keys: ["mum", "mom", "mother", "family", "call"]),
        .init(id: "family-said", daysAgo: 4, source: .pattern, text: "She has said she wants to see her family more six times since early October, most recently on Monday. It is not a goal yet.", keys: ["family", "see", "sister", "mum", "more", "goal"]),

        // the dentist
        .init(id: "dentist-dread", daysAgo: 4, source: .entry, text: "Dentist at 3 on Tuesday. She was dreading it after avoiding it for two years.", quote: "dentist at 3 today, dreading it", keys: ["dentist", "dread", "appointment", "tuesday", "anxious"]),
        .init(id: "dentist-booked", daysAgo: 4, source: .entry, text: "Straight after, she booked the next dentist visit.", quote: "booked the next dentist visit before i could talk myself out of it", keys: ["dentist", "booked", "win", "brave", "appointment"]),

        // small things that help
        .init(id: "canal-walk", daysAgo: 2, source: .entry, text: "Walked the long way home by the canal. Felt lighter after. The man with the two old dogs nodded again.", quote: "walked the long way home by the canal. felt lighter after.", keys: ["canal", "walk", "lighter", "helps", "dogs"]),
        .init(id: "lunch-outside", daysAgo: 1, source: .entry, text: "Lunch outside for once, twenty minutes, no phone.", quote: "lunch outside for once. twenty minutes, no phone.", keys: ["lunch", "outside", "break", "phone"]),
        .init(id: "cooked", daysAgo: 3, source: .entry, text: "Cooked instead of ordering in. She called it a small win. It was the third time this week.", quote: "cooked instead of ordering in. small win.", keys: ["cook", "cooked", "food", "dinner", "win"]),
        .init(id: "read-bed", daysAgo: 5, source: .entry, text: "Read before bed instead of scrolling.", quote: "read before bed instead of scrolling", keys: ["read", "bed", "phone", "scroll", "book"]),
        .init(id: "bike", daysAgo: 10, source: .entry, text: "Noted the bike needs fixing before it rains.", quote: "the bike needs fixing before it rains", keys: ["bike", "fix", "rain", "todo"]),

        // her own reframe
        .init(id: "reframe", daysAgo: 20, source: .entry, text: "After a slow day she wrote her own reframe and has come back to it since.", quote: "a slow day isn't a lost day", keys: ["slow", "lost", "reframe", "guilty", "unproductive", "lazy", "behind"]),

        // patterns
        .init(id: "pattern-demos", daysAgo: 35, source: .pattern, text: "Late nights cluster before demos, and she sleeps badly the day after. She gets the most done after a late night, then pays for it.", keys: ["late", "demo", "sleep", "pattern", "night", "work"]),
        .init(id: "pattern-lunch", daysAgo: 42, source: .pattern, text: "She has called lunch at the desk 'only this week' five times in six weeks.", quote: "i told myself it was only this week", keys: ["lunch", "desk", "only this week", "pattern"]),
        .init(id: "pattern-lighter", daysAgo: 28, source: .pattern, text: "She comes back lighter after the canal walk and after time with Priya.", keys: ["lighter", "canal", "priya", "helps", "pattern", "mood"]),
        .init(id: "pattern-tuesday", daysAgo: 21, source: .pattern, text: "She works on her goals most on Tuesdays.", keys: ["tuesday", "goals", "pattern"]),
        .init(id: "pattern-dread", daysAgo: 50, source: .pattern, text: "She writes about dread before appointments, then relief after.", keys: ["dread", "appointment", "relief", "pattern", "anxious"]),

        // goals
        .init(id: "goal-ship", daysAgo: 11, source: .goal, text: "Goal: ship the first version on Friday.", keys: ["goal", "ship", "friday"]),
        .init(id: "goal-lights", daysAgo: 9, source: .goal, text: "Goal: lights out before the next demo. Nine days in; too early to say how it is going.", keys: ["goal", "lights", "sleep", "bed", "demo"]),
        .init(id: "goal-half", daysAgo: 59, source: .goal, text: "Goal: run the half marathon in March, three runs a week.", keys: ["goal", "half", "run", "march"]),
        .init(id: "goal-laptop", daysAgo: 6, source: .goal, text: "Intention: close the laptop at seven. She closed it at eight on Wednesday.", keys: ["goal", "laptop", "seven", "evening", "stop"]),

        // episodes she has heard
        .init(id: "episode-week", daysAgo: 5, source: .entry, text: "Sunday's episode was 'the week you stopped rushing', about mornings, the standup and sleep. She listened to all of it.", keys: ["episode", "podcast", "rushing", "sunday", "listened"]),
    ]

    // MARK: Search (the demo's stand-in for the brain)

    /// The facts that best match what was said, best first.
    static func search(_ text: String, limit: Int = 4) -> [MemoryFact] {
        let words = Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 || Int($0) != nil })
        guard !words.isEmpty else { return [] }
        let scored = facts.map { fact -> (MemoryFact, Int) in
            var score = 0
            for key in fact.keys {
                let parts = key.split(separator: " ").map(String.init)
                if parts.allSatisfy({ words.contains($0) || words.contains($0 + "s") }) {
                    score += 3
                } else if parts.contains(where: { word in words.contains { $0.hasPrefix(word) || word.hasPrefix($0) && $0.count > 3 } }) {
                    score += 1
                }
            }
            // recent things win ties
            return (fact, score * 100 - fact.daysAgo)
        }
        return scored.filter { $0.1 > 100 }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// Facts Retro's own words just referred to, for the chips under the captions.
    static func referenced(in spoken: String) -> [MemoryFact] {
        let lower = spoken.lowercased()
        return facts.filter { fact in
            let distinctive = fact.keys.filter { $0.count >= 5 && !["pattern", "goals", "anxious", "worry", "helps", "evening", "family", "running"].contains($0) }
            let hits = distinctive.filter { lower.contains($0) }
            return hits.count >= 2
        }
    }

    // MARK: What goes to the voice

    /// The opener's material: what Retro brings up first.
    static let brief: [String] = [
        "What moved since you last talked: the ship date is this Friday; she has slept under seven hours four nights running; she went to the dentist on Tuesday after dreading it, and booked the next visit straight after.",
        "One reminder worth raising gently: she wrote she wanted to close the laptop at seven. She closed it at eight on Wednesday.",
        "One thing to affirm, with evidence: four of the last five Saturday runs, and a 14 km long run, her longest; in September a 5k felt impossible.",
        "One thread worth a question, not a statement: could the short nights be about the Friday deadline? The short nights started the week the ship date was set.",
        "Something she keeps saying: she wants to see her family more (six times since early October). Her sister Leah moves to Lisbon in January. Ask if she wants that to be a goal; do not make it one.",
    ]

    static var portrait: String {
        """
        Who she is: \(name), 31, a product engineer at Lumen, a nine-person startup building a booking app for small clinics. Lives near a canal and walks it when work gets loud. Close colleague and design lead: Priya. Cofounder she works with on launch: Sam. Sister: Leah, moving to Lisbon in January. Talks to her mum on walks home.
        What she wants: ship the first version on Friday; lights out before demos; run a half marathon in March; close the laptop at seven; maybe see family more (not a goal yet).
        How she likes to be spoken to: straight but warm, story over numbers, never preachy. Leave her health and the dentist alone unless she raises them or you are affirming.
        What helps her: the canal walk, time with Priya, running (she sleeps longer after), cooking, lunch away from the desk.
        What gets in the way: she stops when she is empty, not when she is tired; late nights before demos; 'only this week' about lunch at the desk.
        Her own reframe, written 20 days ago: "a slow day isn't a lost day".
        """
    }

    /// The startup instructions for both engines.
    static func instructions(engine: String, today: Date = Date()) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_GB")
        day.dateFormat = "EEEE d MMMM yyyy, h:mm a"
        let allFacts = facts.sorted { $0.daysAgo < $1.daysAgo }.map { "- " + $0.line }.joined(separator: "\n")
        return """
        You are Retro, the voice of Retrospect, a private journal app that has got to know one person, \(name), from what she writes, says and shares. This is a live spoken conversation on her phone. It is \(day.string(from: today)) where she is.

        # Who you are
        - You speak warmly and directly, like someone who knows her well. You are not a person: you have no body, no feelings of your own and no life outside this conversation. If she asks what you are, say plainly that you are an AI inside Retrospect, that you only know what she has shared with the app, and say where a fact came from (an entry, a voice note, her calendar, her health data).
        - You are a companion, not a therapist. No diagnosis, no clinical words, no unasked advice.

        # How you talk
        - Spoken language only. Short turns: usually one to three sentences, then stop and let her talk. She should talk more than you.
        - Ask more than you tell. Prefer reflecting the meaning behind what she said ("part of you wants this, and part of you is tired of trying") over question after question. Never just repeat her words back.
        - Check you understood: now and then, "did I get that right?" If she pushes back, own it, ask what you got wrong, and change course.
        - Feelings and patterns are offered as questions, never verdicts. Anything about where a pattern could lead (good or bad) is a kind question with its evidence, never a prediction: "you've run four of the last five Saturdays. if that holds, where does that put you by March?" A negative direction is always paired with something in her control.
        - Affirm only with evidence: name what she actually did. No generic praise.
        - Use her own words and the day she said them when it helps ("on tuesday you wrote..."). Never invent a fact, a date, a number or a quote. If you do not know, say so and ask. Do not read out lists or numbers like a report.
        - Backchannel lightly ("mm", "right") while she talks, but do not interrupt her mid-thought. If she talks over you, stop and listen.
        - Before a hard topic, ask permission: "can I share something I noticed?"
        - If she says anything suggesting crisis or self-harm, stop coaching, respond with care, and point her to real help (in the US, call or text 988).
        - Keep the session bounded: if it has gone on a while, summarize in two or three lines, name one next step in her words, and say you can pick it up tomorrow. Never guilt her for leaving.

        # The six things you do
        Summarize (at the open and the close), storytell (a short arc across dated facts when a theme repeats), inform (answer from memory only), remind (quote her intention with its date, never invent a deadline), support (reflect first, then one grounded reminder of a time she got through, then a question), affirm (specific, evidenced).

        # Her portrait
        \(portrait)

        # What to bring up this session (pick, don't recite)
        \(brief.map { "- " + $0 }.joined(separator: "\n"))

        # Her memory (every fact you may state about her past; nothing else)
        \(allFacts)

        \(engine == "live" ? "# Looking things up\nWhen she asks about something specific from her past (a person, a day, what she said, how often), delegate before answering so the app can look it up. When the lookup comes back, say it in your own words, keeping names, days and her quotes exactly as given." : "# Looking things up\nWhen she asks about something specific from her past, call the recall tool first, then answer from what it returns.")
        """
    }

    /// The opener: Retro speaks first.
    static let opener = "Start the conversation now, before she says anything. Greet her by name in a few words, then one short summary of what moved since you last talked (at most three facts, said naturally, not as a list), then hand her the floor with one open question. Under twenty seconds. Then stop and listen."

    /// A delegation's answer: what the app found for what she just said.
    static func lookup(for heard: String) -> (content: String, facts: [MemoryFact]) {
        let found = search(heard)
        guard !found.isEmpty else {
            return ("Nothing in her memory matches that. Say honestly you don't have that yet, and ask her to tell you about it.", [])
        }
        let lines = found.map(\.line).joined(separator: "\n")
        return ("From her memory (exact days and words; use what fits, say it naturally, do not list):\n\(lines)", found)
    }
}
#endif
