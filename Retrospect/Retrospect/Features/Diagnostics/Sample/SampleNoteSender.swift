//
//  SampleNoteSender.swift
//  "what's going on?": a note sender that takes a moment and then answers as its scenario says, for the lab
//  page, previews and tests of the sheet. It sends nothing anywhere.
//
import Foundation
import SwiftUI

#if DEBUG
@MainActor
final class SampleNoteSender: Flows.NoteSending {
    enum Scenario {
        case online
        case offline
        case failing
        /// Never answers: the sheet stays on "sending".
        case slow
    }

    var scenario: Scenario
    let from: Platform.Diagnostics.Screen?
    private(set) var notes: [Flows.Note] = []
    private(set) var openings = 0

    init(scenario: Scenario = .online, from: Platform.Diagnostics.Screen? = .journal) {
        self.scenario = scenario
        self.from = from
    }

    var isOnline: Bool {
        get async { scenario != .offline }
    }

    func origin() async -> Platform.Diagnostics.Screen? {
        from
    }

    func opened() async {
        openings += 1
    }

    func send(_ note: Flows.Note) async -> Flows.NoteOutcome {
        notes.append(note)
        switch scenario {
        case .online:
            try? await Task.sleep(for: .seconds(0.8))
            return .sent
        case .offline:
            return .offline
        case .failing:
            try? await Task.sleep(for: .seconds(0.8))
            return .failed
        case .slow:
            try? await Task.sleep(for: .seconds(600))
            return .failed
        }
    }
}

/// Lab page "say": the settings rows over a page, with the sheet opening from its row.
struct SaySomethingGallery: View {
    @State private var notes = SampleNoteSender(scenario: .online)
    @State private var reports = SampleReportSender(scenario: .online)

    var body: some View {
        RSheetHost {
            ScrollView {
                VStack(alignment: .leading, spacing: RSpace.group) {
                    Text("settings").rText(.inkTitle).foregroundStyle(RColor.textPrimary)
                        .padding(.horizontal, RDimension.spaceScreenMargin)
                    DiagnosticsSettingsGroup()
                }
                .padding(.vertical, RDimension.spaceScreenMargin)
            }
            .background(RColor.backgroundCanvas)
            .sendReport(bottomInset: RDimension.spaceScreenMargin)
        }
        .environment(\.reportSender, reports)
        .environment(\.noteSender, notes)
    }
}

/// One state of the sheet, drawn as the sheet draws it, for previews.
private struct SaySomethingState: View {
    @State private var model: SaySomethingModel
    private let sendsAtOnce: Bool

    init(_ scenario: SampleNoteSender.Scenario = .online, words: String = "", about: Flows.Note.About? = nil, sends: Bool = false) {
        let model = SaySomethingModel(sender: SampleNoteSender(scenario: scenario))
        model.words = words
        model.about = about
        _model = State(initialValue: model)
        sendsAtOnce = sends
    }

    var body: some View {
        SaySomethingSheet(model: model)
            .padding(.horizontal, RDimension.layoutSheetInset)
            .padding(.top, RSpace.group)
            .background(RColor.backgroundCanvas)
            .task {
                if sendsAtOnce {
                    await model.send()
                }
            }
    }
}

private let sampleLine = "i got to the calendar page and wasn't sure what happens next"

#Preview("say something · in settings") { SaySomethingGallery() }
#Preview("say something · empty") { SaySomethingState() }
#Preview("say something · written") { SaySomethingState(words: sampleLine, about: .problem) }
#Preview("say something · sending") { SaySomethingState(.slow, words: sampleLine, about: .idea, sends: true) }
#Preview("say something · failed") { SaySomethingState(.failing, words: sampleLine, sends: true) }
#Preview("say something · offline") { SaySomethingState(.offline, words: sampleLine, about: .love, sends: true) }
#Preview("say something · over 1,000") { SaySomethingState(words: String(repeating: "too many words. ", count: 64)) }
#Preview("say something · large type") { SaySomethingState(words: sampleLine, about: .problem).dynamicTypeSize(.accessibility3) }
#Preview("say something · dark") { SaySomethingState(words: sampleLine, about: .love).preferredColorScheme(.dark) }
#endif
