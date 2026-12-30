//
//  JournalPlanLine.swift
//  PW.everyone (contract 01 §8): where Retro's reply would be, when the reply needs a plan. One quiet line, never
//  an error and never silence: "retro replies with a plan." and, in the accent, "see the plans", which opens
//  them. The message above it is sent and kept; this line is only about the reply.
//
import SwiftUI

struct JournalPlanLine: View {
    /// Where "show the plans" is said; nil on sample pages, where the line is drawn and a tap does nothing.
    @Environment(\.planGate) private var planGate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            planGate?.raise(.reply)
        } label: {
            (Text(Flows.PlanGate.Reason.reply.quietLine).foregroundStyle(RColor.textLabel)
                + Text(" ")
                + Text(Flows.PlanGate.Reason.seePlans).foregroundStyle(RColor.accentText))
                .rText(.textMd)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: RDimension.sizeTouchTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .rPress(kind: .dim)
        .accessibilityLabel(Self.spoken)
        .accessibilityHint("opens the plans")
        .accessibilityIdentifier("journal.retroNeedsPlan")
        // it takes the place of the thinking dots without a jump: blurred in, as a line that comes and goes does
        .transition(.rBlurReplace(reduceMotion: reduceMotion))
    }

    /// What VoiceOver reads: the line, then what the tap does.
    static let spoken = "\(Flows.PlanGate.Reason.reply.quietLine) \(Flows.PlanGate.Reason.seePlans)"
}
