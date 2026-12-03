//
//  RRetroLine.swift
//  M14 C30.2: Retro's words in the thread (design-system/components/message.md "theirs";
//  Paper c:message/theirs/rest 1FL9-0, arriving C53-0). No bubble, mark, avatar or name: since F505 / F543 in
//  Hedvig Letters Serif 17 / 25 at optical size 17 (the same size as the person's words, which stay sans), text.primary,
//  straight on the page between the page margins and the full column wide, wrapping where lines naturally fill.
//  New words land with a little ink bleed that dries over 560 ms, line by line (RInkBleed, F507); Reduce Motion:
//  they just appear.
//
import SwiftUI

struct RRetroLine: View {
    /// One thing Retro says, with an identity that stays put while lines are added (v1: the
    /// entry's client id; v2: the streamed line's id).
    struct Line: Identifiable, Hashable {
        let id: String
        let text: String
    }

    /// What Retro says, a line at a time. v1 passes one acknowledgement.
    let lines: [Line]
    /// True while Retro is still speaking (v2's streaming): each new line bleeds in as it lands.
    var arriving = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            ForEach(lines) { line in
                RRetroInk(text: line.text)
                    // one path: only the transition depends on `arriving`, so a line never
                    // changes identity when streaming ends
                    .transition(arriving ? .rInkBleed(reduceMotion: reduceMotion) : .identity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // in only when it's added to the thread (a turn landing), never on scrolling back to it
        .transition(.rInkBleed(reduceMotion: reduceMotion))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("retrospect: \(lines.map(\.text).joined(separator: " "))")
    }
}

/// One line of Retro's words in Hedvig. When the text changes in place (more words streamed on, or the
/// acknowledgement giving way to the reply) only what is new bleeds and dries; what was already there stays as it
/// is, dry or still drying on its own clock (`RInkLedger`).
struct RRetroInk: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rInkArrival) private var arrival
    /// What of `text` is dry and what is wet, as of the last change this view noted.
    @State private var ledger: RInkLedger

    init(text: String) {
        self.text = text
        _ledger = State(initialValue: RInkLedger(text))
    }

    private static var clock: TimeInterval {
        Date.now.timeIntervalSinceReferenceDate
    }

    /// The ledger for the text being drawn. In the pass where `text` has changed and `onChange` hasn't run yet, the
    /// new words are already marked wet, so they never show dry for a frame.
    private var drawn: RInkLedger {
        if reduceMotion {
            return RInkLedger(text)
        }
        return ledger.taking(text, at: Self.clock)
    }

    var body: some View {
        // the frame clock runs only while something is wet
        TimelineView(.animation(paused: ledger.driesAt == nil)) { timeline in
            Self.words(drawn)
                .rText(.retroReading)
                .foregroundStyle(RColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textRenderer(RInkBleed(arrival: arrival, now: timeline.date.timeIntervalSinceReferenceDate))
        }
        .onChange(of: text) { _, new in
            if reduceMotion {
                ledger = RInkLedger(new)
            } else {
                ledger.take(new, at: Self.clock)
            }
        }
        .task(id: ledger.driesAt) {
            // once the last words are dry the pieces fold back into plain text and the clock stops
            guard let driesAt = ledger.driesAt else { return }
            do { try await Task.sleep(for: .seconds(max(0, driesAt - Self.clock))) } catch { return }
            ledger.settle(at: driesAt)
        }
    }

    /// The text, its wet stretches marked with when they arrived.
    private static func words(_ ledger: RInkLedger) -> Text {
        ledger.pieces.reduce(Text(verbatim: "")) { words, piece in
            let part = Text(piece.text)
            return words + (piece.start.map { part.customAttribute(RInkFresh(start: $0)) } ?? part)
        }
    }
}

extension View {
    /// Announces Retro's acknowledgement once, for the entry this session watched go from sending
    /// to sent. The host passes that entry's id (nil until one lands here) and its line. A thread
    /// loaded already sent, or scrolled back to, never announces: only a change of id does.
    func rRetroAnnouncement(landed clientEntryId: String?, line: String?) -> some View {
        onChange(of: clientEntryId) { _, landed in
            guard landed != nil, let line else { return }
            AccessibilityNotification.Announcement("retrospect: \(line)").post()
        }
    }
}

#if DEBUG
/// Lab page "retro": Retro's acknowledgement at rest, a long reply that wraps, the reply taking the
/// acknowledgement's place (the same line, its words swapped: it bleeds whole, line by line), and an
/// acknowledgement landing after a send (sending, then sent a second later).
/// `-DesignLabAutoplay` sends a few times, for recordings.
struct RRetroLineGallery: View {
    @State private var sent = 0
    @State private var sending = false
    /// The entry this session watched go from sending to sent.
    @State private var landed: String?
    @State private var replied = false
    private static let reply = "third monday like that. what's different about mondays? you slept under six hours before each of them."
    private let acknowledgements = Flows.Journal.Acknowledgements.lines

    private var latest: RRetroLine.Line? {
        landed.map { RRetroLine.Line(id: $0, text: acknowledgements[(sent - 1) % acknowledgements.count]) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space6) {
                caption("acknowledgement")
                RRetroLine(lines: [.init(id: "rest", text: acknowledgements[0])])
                caption("a long line fills the page between the margins")
                RRetroLine(lines: [.init(id: "long", text: "third monday like that. what's different about mondays?")])
                caption("the reply takes the acknowledgement's place")
                RRetroLine(lines: [.init(id: "swap", text: replied ? Self.reply : acknowledgements[0])])
                RPill(title: replied ? "acknowledge" : "reply", style: .raised) { replied.toggle() }
                caption("landing after a send")
                VStack(alignment: .leading, spacing: RDimension.space2) {
                    if let latest {
                        RRetroLine(lines: [latest])
                            .id(latest.id)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: RDimension.sizeTouchTarget, alignment: .topLeading)
                .rRetroAnnouncement(landed: landed, line: latest?.text)
                RPill(title: "send", style: .raised) { Task { await send() } }
                    .disabled(sending)
            }
            .padding(RDimension.spaceScreenMargin)
        }
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-DesignLabAutoplay") else { return }
            for _ in 0 ..< 3 {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                await send()
            }
        }
    }

    /// Sending, then sent a second later: only then does the line land.
    private func send() async {
        sending = true
        defer { sending = false }
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        sent += 1
        landed = "entry-\(sent)"
    }

    private func caption(_ text: String) -> some View {
        Text(text).rText(.label).foregroundStyle(RColor.textLabel)
    }
}

#Preview("retro line") { RRetroLineGallery() }
#endif
