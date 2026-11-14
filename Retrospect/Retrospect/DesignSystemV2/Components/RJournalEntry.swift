//
//  RJournalEntry.swift
//  A journal you completed, in the thread (design-system/components/journal-entry.md; founder,
//  5 Nov: "i don't want messaging a bot"). Plain page text in the composer's own face, so the
//  words look the same written and finished, full width from the leading margin, with no bubble.
//  One quiet line above them carries the date, the time and where the entry stands: "saving…",
//  "saved", "waiting to send", or "not sent · tap to retry", the one state that asks for a tap.
//  The flow owns the delivery (the host maps the entry's outbox state) and the thread its spacing.
//  An entry that measures over 5 lines at the current width and text size starts collapsed at 5, with
//  a soft fade and a quiet "more" (then "less"); shorter ones carry no control. Lines are measured as
//  rendered, so Dynamic Type just works. The open state lives on the row and resets on relaunch.
//
import SwiftUI

struct RJournalEntry: View {
    /// Your words, exactly as you wrote or said them.
    let text: String
    /// The date and time ("today · 9:41").
    let stamp: String
    var delivery: RMessageBubble.Delivery = .sent
    /// Sends it again (the host's retry for this entry); only used when it didn't send.
    var retry: () -> Void = {}

    /// Lines shown before an entry folds.
    static let collapsedLines = 5

    /// True when the full text is taller than its first `collapsedLines` lines (measured, not counted).
    static func isTruncated(fullHeight: CGFloat, clampedHeight: CGFloat) -> Bool {
        clampedHeight > 0 && fullHeight > clampedHeight + 1
    }

    /// The control's word for where the entry stands.
    static func toggleWord(expanded: Bool) -> String { expanded ? "less" : "more" }

    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var clampedHeight: CGFloat = 0

    /// Where the entry stands, in the line above the words.
    static func status(_ delivery: RMessageBubble.Delivery) -> String {
        switch delivery {
        case .sent: "saved"
        case .sending: "saving…"
        case .waiting: "waiting to send"
        case .notSent: "not sent · tap to retry"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            if delivery == .notSent {
                Button(action: retry) { meta }
                    .rPress(kind: .dim)
            } else {
                meta
            }
            words
            if truncated {
                toggle
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(RHaptic.error, trigger: delivery == .notSent) { old, new in !old && new }
        .accessibilityElement(children: .contain)
    }

    private var truncated: Bool {
        Self.isTruncated(fullHeight: fullHeight, clampedHeight: clampedHeight)
    }

    private var folded: Bool {
        truncated && !expanded
    }

    private var wordsText: some View {
        Text(text)
            .rText(.composerText)
            .foregroundStyle(RColor.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The full text always sits in the tree (so VoiceOver reads all of it and copy gets all of it);
    /// folding only crops its height to the first five rendered lines.
    private var words: some View {
        let fade = clampedHeight / CGFloat(Self.collapsedLines)
        return wordsText
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: folded ? clampedHeight : (truncated ? fullHeight : nil), alignment: .top)
            .clipped()
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0), // literal-ok: a mask, only alpha counts
                        .init(color: .black, location: folded ? max(0, 1 - fade / max(clampedHeight, 1)) : 1), // literal-ok: a mask, only alpha counts
                        .init(color: .black.opacity(folded ? 0 : 1), location: 1), // literal-ok: a mask, only alpha counts
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .background(alignment: .top) {
                // two unseen copies measure the rendered height: whole, and cut at five lines
                ZStack(alignment: .top) {
                    wordsText.fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                    wordsText.lineLimit(Self.collapsedLines).fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { clampedHeight = $0 }
                }
                .hidden()
                .accessibilityHidden(true)
            }
            .rAnimation(RMotion.standard(RNumber.motionDurationBase), value: expanded)
    }

    private var toggle: some View {
        Button {
            expanded.toggle()
        } label: {
            Text(LocalizedStringKey(Self.toggleWord(expanded: expanded)))
                .rText(.label)
                .foregroundStyle(RColor.textLabel)
                .padding(.vertical, RDimension.space2)
                .contentShape(Rectangle())
        }
        .rPress(kind: .dim)
        .padding(.vertical, -RDimension.space2)
        .accessibilityLabel(expanded ? "collapse entry" : "expand entry")
        .accessibilityHint(expanded ? "shows the first five lines" : "shows the whole entry")
    }

    private var meta: some View {
        let colour = delivery == .notSent ? RColor.statusDangerText : RColor.textLabel
        return Text("\(stamp) · \(Text(Self.status(delivery)).foregroundStyle(colour))")
            .rText(.label)
            .foregroundStyle(RColor.textLabel)
            .contentTransition(.interpolate)
            .rAnimation(RMotion.standard(RNumber.motionDurationSlow), value: delivery)
    }
}

extension View {
    /// VoiceOver's word for an entry this session watched land, once: the page has no reply to read.
    func rEntrySavedAnnouncement(landed clientEntryId: String?) -> some View {
        onChange(of: clientEntryId) { _, landed in
            guard landed != nil else { return }
            AccessibilityNotification.Announcement(String(localized: "saved")).post()
        }
    }
}

#if DEBUG
#Preview("journal entry") {
    VStack(spacing: RDimension.space8) {
        RJournalEntry(text: "the standup went fine. i dreaded it for nothing.", stamp: "today · 9:41")
        RJournalEntry(text: "walked the long way home.", stamp: "today · 12:10", delivery: .sending)
        RJournalEntry(text: "no signal on the train.", stamp: "today · 17:32", delivery: .waiting)
        RJournalEntry(text: "this one didn't go.", stamp: "today · 21:05", delivery: .notSent)
        RJournalEntry(text: String(repeating: "the long walk home, the canal, the light going. ", count: 12), stamp: "today · 22:10")
    }
    .padding(RDimension.spaceScreenMargin)
    .background(RColor.backgroundCanvas)
}
#endif
