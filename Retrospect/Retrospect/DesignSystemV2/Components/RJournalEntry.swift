//
//  RJournalEntry.swift
//  A journal you completed, in the thread (design-system/components/journal-entry.md; founder,
//  5 Nov: "i don't want messaging a bot"). Plain page text in the composer's own face, so the
//  words look the same written and finished, full width from the leading margin, with no bubble.
//  One quiet line above them carries the date, the time and where the entry stands: "saving…",
//  "saved", "waiting to send", or "not sent · tap to retry", the one state that asks for a tap.
//  The flow owns the delivery (the host maps the entry's outbox state) and the thread its spacing.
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
            Text(text)
                .rText(.composerText)
                .foregroundStyle(RColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(RHaptic.error, trigger: delivery == .notSent) { old, new in !old && new }
        .accessibilityElement(children: .contain)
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
    }
    .padding(RDimension.spaceScreenMargin)
    .background(RColor.backgroundCanvas)
}
#endif
