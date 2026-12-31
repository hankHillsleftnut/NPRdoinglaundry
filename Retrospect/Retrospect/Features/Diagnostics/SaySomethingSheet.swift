//
//  SaySomethingSheet.swift
//  "what's going on?" (contract 00 §5c): one line to the people who make retro. Not drawn in Paper, so it is
//  built from the system's own parts by the sheet rules (design-system/components/sheet-and-dialog.md), as
//  "send a report" is: a title, one field that is ready to type in at once, an optional pick of what it is about
//  (flat pills; the chosen one carries a tick), a line saying what goes with the words, and the lit send pinned
//  at the foot. Only the send is raised. The words stay through a close, a failed send and an offline one.
//
import SwiftUI

struct SaySomethingSheet: View {
    @Bindable var model: SaySomethingModel

    @FocusState private var wordsFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: RSpace.group) {
            VStack(alignment: .leading, spacing: RSpace.pair) {
                Text(SaySomethingCopy.title)
                    .rText(.displayTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(SaySomethingCopy.lead)
                    .rText(.bodyReading)
                    .foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: RSpace.group) {
                    wordsField
                    aboutPick
                }
            }
            .scrollClipDisabled()
            .scrollDismissesKeyboard(.interactively)
            .frame(minHeight: RDimension.space0, maxHeight: .infinity)
            RButton(title: SaySomethingCopy.send, status: Self.buttonStatus(for: model)) {
                Task { await model.send() }
            }
            .accessibilityIdentifier("saySomething.send")
        }
        .padding(.bottom, RDimension.spaceScreenMargin)
        // the footnotes come and go quietly; with reduce motion they change at once
        .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationBase), value: footnotes)
        .task {
            // ready to type at once: the keyboard comes up with the sheet
            wordsFocused = true
            await model.opened()
        }
    }

    /// The send's state: off with its reason while there is nothing to send or too much, busy while it goes,
    /// and back to rest with the reason under it when it did not go.
    static func buttonStatus(for model: SaySomethingModel) -> RButton.Status {
        if model.isOver {
            return .disabled(reason: SaySomethingCopy.over)
        }
        switch model.phase {
        case .sending: return .pending
        case .failed: return .error(SaySomethingCopy.failed)
        case .offline: return .error(SaySomethingCopy.offlineFailed)
        case .editing: return model.isEmpty ? .disabled(reason: SaySomethingCopy.empty) : .rest
        }
    }

    /// What the lines under the field say now (also what their animation follows).
    private var footnotes: [String] {
        var lines = [SaySomethingCopy.goesWith(model.origin)]
        if !model.isOnline, model.phase != .offline {
            lines.append(SaySomethingCopy.offline)
        }
        return lines
    }

    private var prompt: Text {
        Text(SaySomethingCopy.prompt).foregroundStyle(RColor.textPlaceholder)
    }

    private var wordsField: some View {
        VStack(alignment: .leading, spacing: RSpace.pair) {
            RSunkenField(alignment: .top, radius: RDimension.radiusField) {
                EmptyView()
            } content: {
                TextField("", text: $model.words, prompt: prompt, axis: .vertical)
                    .rText(.body)
                    .foregroundStyle(RColor.textPrimary)
                    .tint(RColor.textPrimary)
                    .lineLimit(3 ... 8)
                    .focused($wordsFocused)
                    .padding(.horizontal, RDimension.space2)
                    .padding(.vertical, RDimension.space3)
                    .accessibilityLabel(SaySomethingCopy.title)
                    .accessibilityIdentifier("saySomething.words")
            } trailing: {
                EmptyView()
            }
            .disabled(model.phase == .sending)
            HStack(alignment: .firstTextBaseline, spacing: RSpace.item) {
                VStack(alignment: .leading, spacing: RSpace.inside) {
                    ForEach(footnotes, id: \.self) { line in
                        Text(line)
                            .rText(.metaLine)
                            .foregroundStyle(RColor.textLabel)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(reduceMotion ? .identity : .opacity.animation(RMotion.standard(RNumber.motionDurationBase)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if model.showsCount {
                    Text(SaySomethingCopy.count(model.length))
                        .rText(.metaLine)
                        .foregroundStyle(model.isOver ? RColor.statusDangerText : RColor.textLabel)
                        .monospacedDigit()
                        .accessibilityLabel("\(model.length) of 1,000 characters")
                        .accessibilityIdentifier("saySomething.count")
                }
            }
        }
    }

    private var aboutPick: some View {
        VStack(alignment: .leading, spacing: RSpace.pair) {
            RSectionLabel(title: SaySomethingCopy.aboutLabel)
            // side by side; under each other when the words are too large to fit
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RSpace.item) { aboutPills }
                VStack(alignment: .leading, spacing: RSpace.pair) { aboutPills }
            }
        }
        .disabled(model.phase == .sending)
        .sensoryFeedback(RHaptic.select, trigger: model.about)
    }

    /// One flat pill for each thing a note may be about. Tapping the chosen one lets go of it: the pick is optional.
    private var aboutPills: some View {
        ForEach(Flows.Note.About.allCases, id: \.self) { about in
            let chosen = model.about == about
            RPill(title: SaySomethingCopy.title(for: about), symbol: chosen ? "checkmark" : nil, style: .neutral) {
                model.about = chosen ? nil : about
            }
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("saySomething.about.\(about.rawValue)")
        }
    }
}
