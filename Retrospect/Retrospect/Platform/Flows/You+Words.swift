import Foundation

extension Flows {
    /// Presentation words only. Dates and the clock are explicit so their wording is testable.
    enum YouWords {
        static func search(_ search: Backend.You.Search) -> Answer {
            let found = search.outcome == .found
            let reason: AbstainReason? = found ? nil : (
                search.outcome == .unknown ? .unknown : AbstainReason(rawValue: search.abstain?.reason.rawValue ?? "") ?? .unknown
            )
            // Y.live-steps: the brain numbers sources by rank, so an answer cited 8 and 12 as readily as 1.
            // Here a source is numbered by where the answer first rests on it (1, 2, 3 as you read), the
            // sources the answer uses lead in that order, and the ones it only read follow, unnumbered.
            let sentences = search.sentences.prefix(5)
            let shown = search.sources.prefix(15)
            var order: [Int] = []
            for cite in sentences.flatMap(\.cites) where shown.contains(where: { $0.n == cite }) && !order.contains(cite) {
                order.append(cite)
            }
            let number: (Int) -> Int? = { n in order.firstIndex(of: n).map { $0 + 1 } }
            let rows = shown.map { source in
                SourceResult(
                    id: source.source.kind.rawValue + ":" + source.source.id,
                    number: number(source.n),
                    title: title(source.title, text: source.snippet, kind: kind(source.kindLabel, via: source.via), via: source.via),
                    meta: [kind(source.kindLabel, via: source.via), month(source.date)].compactMap { $0 }.joined(separator: " · "),
                    symbol: symbol(source.via),
                    open: open(source.source, via: source.via)
                )
            }
            return Answer(
                kind: found ? .found : .abstained,
                headline: sentences.map { Cited($0.text, sources: $0.cites.compactMap(number)) },
                secondLine: nil,
                secondLineIsGuess: false,
                sources: rows.filter { $0.number != nil }.sorted { ($0.number ?? 0) < ($1.number ?? 0) } + rows.filter { $0.number == nil },
                abstainReason: reason
            )
        }

        /// The fast list (Y.live-steps): the same rows, before any answer, so none has a number.
        static func found(_ found: Backend.You.Found) -> [SourceResult] {
            found.sources.prefix(15).map { source in
                SourceResult(
                    id: source.source.kind.rawValue + ":" + source.source.id,
                    number: nil,
                    title: title(source.title, text: "", kind: kind(source.kindLabel, via: source.via), via: source.via),
                    meta: [kind(source.kindLabel, via: source.via), month(source.date)].compactMap { $0 }.joined(separator: " · "),
                    symbol: symbol(source.via),
                    open: open(source.source, via: source.via)
                )
            }
        }

        /// Claims open their node sheet; entries and saved links use their supported pages.
        static func open(_ source: Backend.You.SourceRef, via: Backend.You.Via) -> SourceOpen? {
            switch source.kind {
            case .fact, .answer: return .node(.init(kind: source.kind.rawValue, id: source.id))
            case .entry:
                if ownWords.contains(via) {
                    return .entry(id: source.id)
                }
                return .source(kind: "entry", id: source.id)
            case .saved: return .source(kind: "saved", id: source.id)
            case .pattern, .turn, .unknown: return nil
            }
        }

        /// The glyph for a kind of source, in a row's well before the row has a number.
        static func symbol(_ via: Backend.You.Via) -> String {
            symbolByVia[via] ?? "doc.text"
        }

        private static let symbolByVia: [Backend.You.Via: String] = [
            .journal: "pencil", .voice: "waveform", .conversation: "bubble.left", .calendar: "calendar", .mail: "envelope",
            .health: "heart", .saved: "link", .listening: "headphones",
        ]

        /// Typed or said by the person: these open the journal's own page, and their first line is quoted.
        static let ownWords: [Backend.You.Via] = [.journal, .voice, .conversation]

        /// The kind word for a row or a source page: the server's, or (an older server) one from `via`.
        /// Never "unknown": a thing we can't name is an "item".
        static func kind(_ label: String?, via: Backend.You.Via) -> String {
            if let label = label?.trimmingCharacters(in: .whitespaces), !label.isEmpty, label != "unknown" {
                return label
            }
            return kindByVia[via] ?? "item"
        }

        private static let kindByVia: [Backend.You.Via: String] = [
            .journal: "your note", .voice: "voice note", .conversation: "conversation", .calendar: "calendar",
            .mail: "mail", .health: "health", .document: "doc", .saved: "saved link", .listening: "listening",
        ]

        /// A source's name: the server's title, or (an older server) the first line of `text` that says
        /// something, with any leading "#" off; your own words go in quotes. Last resort: the kind word.
        static func title(_ title: String?, text: String, kind: String, via: Backend.You.Via) -> String {
            let given = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let line = given.isEmpty || given == "unknown" ? firstLine(text) : given
            guard !line.isEmpty else { return kind }
            return ownWords.contains(via) && line != kind ? "\"\(line)\"" : line
        }

        /// The first line with a letter or digit in it, without leading heading, quote or list marks.
        static func firstLine(_ text: String) -> String {
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = raw.drop { "#>-*+ \t".contains($0) }.trimmingCharacters(in: .whitespaces)
                if line.contains(where: { $0.isLetter || $0.isNumber }), line.lowercased() != "untitled document" {
                    return line
                }
            }
            return ""
        }

        static func node(_ node: Backend.You.Node, now: Date, calendar: Calendar = .current) -> Node {
            let claim = node.claim
            let ref = NodeRef(kind: claim?.ref.kind.rawValue ?? node.ref.kind.rawValue, id: claim?.ref.id ?? node.ref.id)
            let meta: String
            if let claim {
                let moved = claim.movedAt.map { relative($0, now: now, calendar: calendar) } ?? "at an unknown time"
                meta = "\(claim.sureness.rawValue) · from \(claim.sourceCount) things · moved \(moved)"
            } else {
                meta = "comes up \(node.mentions ?? 0) times"
            }
            return Node(
                id: ref.id, ref: ref, confirmed: claim?.confirmed ?? false, canConfirm: claim?.canConfirm ?? false,
                kind: node.kindLabel, name: node.name, belief: claim?.text ?? node.name, meta: meta,
                restsOn: node.evidence.sorted { ($0.date ?? "") > ($1.date ?? "") }.map(evidence),
                linked: node.linked.map(\.label)
            )
        }

        static func evidence(_ evidence: Backend.You.Evidence) -> Evidence {
            let kind: Evidence.Kind = evidence.via == .calendar ? .calendar : (ownWords.contains(evidence.via) ? .yourWords : .record)
            let label = kind == .yourWords ? "your words" : evidence.via.rawValue
            return Evidence(
                id: evidence.source.kind.rawValue + ":" + evidence.source.id,
                kind: kind,
                meta: [day(evidence.date), label].compactMap { $0 }.joined(separator: " · "),
                words: evidence.excerpt
            )
        }

        static func understanding(_ understanding: Backend.You.Understanding) -> WhatIKnow {
            let order = Backend.You.AreaID.allCases
            let areas = understanding.areas.sorted {
                (order.firstIndex(of: $0.id) ?? order.count) < (order.firstIndex(of: $1.id) ?? order.count)
            }.map { area in
                KnownArea(id: area.id.rawValue, title: title(area.id), answers: area.silent ? [] : area.answers.map { answer in
                    KnownAnswer(
                        id: answer.id,
                        question: answer.question,
                        answer: answer.answer,
                        howSure: HowSure(words: answer.sureness.rawValue, level: answer.dots),
                        restsOn: answer.sourceCount
                    )
                }, quietLine: area.silent || area.answers.isEmpty ? quiet(area.id) : nil)
            }
            let letter = (understanding.letter?.paragraphs ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return WhatIKnow(
                changedThisWeek: understanding.moved.since == nil ? nil : understanding.moved.answersChanged, areas: areas, letter: letter
            )
        }

        static func title(_ area: Backend.You.AreaID) -> String {
            switch area {
            case .who: "who you are"
            case .want: "what you want"
            case .do: "what you do"
            case .attention: "where your attention goes"
            case .people: "the people around you"
            case .how: "how you work"
            case .inTheWay: "what gets in the way"
            case .speak: "how you speak"
            case .unknown: "other"
            }
        }

        /// Draft copy for the founder's batch still.
        static func quiet(_ area: Backend.You.AreaID) -> String {
            switch area {
            case .who: "i'm still getting to know you. tell me about yourself whenever you like."
            case .want: "i don't know much about what you want yet. there's room to work it out together."
            case .do: "i'm still learning what your days hold. tell me about one whenever you like."
            case .attention: "i'm still learning what draws your attention. tell me what stayed with you."
            case .people: "i don't know much about your people yet. tell me about them whenever you like."
            case .how: "i'm still learning how you work. tell me what makes a day feel good."
            case .inTheWay: "i don't know what gets in your way yet. you can talk it through here."
            case .speak: "i'm still getting to know your voice. say it in your own words."
            case .unknown: "there's more to learn about you. tell me whenever you like."
            }
        }

        /// YO-3. A document, record or saved link has a name and a kind line ("doc · dec 2023"); when its
        /// whole text is its name (a calendar line), the text is not said twice.
        static func source(_ source: Backend.You.Source) -> SourceEntry {
            let kind = kind(source.kindLabel, via: source.via)
            let name = title(source.title == source.via.rawValue ? nil : source.title, text: source.body, kind: kind, via: .other)
            let body = source.body.trimmingCharacters(in: .whitespacesAndNewlines)
            return SourceEntry(
                id: source.source.id,
                words: body == name ? "" : source.body,
                meta: [kind, month(source.date)].compactMap { $0 }.joined(separator: " · "),
                read: true,
                supports: [],
                title: name
            )
        }

        static func sources(_ sources: [Backend.You.ListedSource]) -> [SourceSummary] {
            sources.filter { $0.status != .comingSoon }.map { SourceSummary(name: $0.name, status: $0.status) }
        }

        static func relative(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
            switch days {
            case 0: return "today"
            case 1: return "yesterday"
            case 2 ... 13: return "last week"
            default:
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.dateFormat = "MMMM"
                return "in " + formatter.string(from: date).lowercased()
            }
        }

        /// "2024-03-02" → "mar 2024" (a source row's and a source page's date).
        static func month(_ text: String?) -> String? {
            formatted(text, as: "MMM yyyy")
        }

        static func day(_ text: String?) -> String? {
            formatted(text, as: "d MMM")
        }

        private static func formatted(_ text: String?, as format: String) -> String? {
            guard let text else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .gmt
            formatter.dateFormat = "yyyy-MM-dd"
            guard let date = formatter.date(from: text) else { return nil }
            formatter.dateFormat = format
            return formatter.string(from: date).lowercased()
        }
    }
}
