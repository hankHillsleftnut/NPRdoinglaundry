//
//  QuestionsChatThread.swift
//  O.chat: the questions page's middle when the questions are a chat (`Flows.chatInFirstRun`). The journal's own
//  parts: Retro's words straight on the page (`RRetroLine`), yours in your bubble (`RMessageBubble`), what you are
//  saying now in the bubble it will become. A short chat hangs from the top and writes downward (F545); a longer one
//  rests at its end, above the composer. The top row, the composer, the haptics and the announcements stay
//  `QuestionsPage`'s. `notices` is what the page says under the newest line (mic off, not kept).
//
import SwiftUI

struct QuestionsChatThread<Notices: View>: View {
    let model: QuestionsModel
    let margin: CGFloat
    @ViewBuilder let notices: Notices

    @State private var room: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static var thinkingLine: String {
        "thinking…"
    }

    /// The thread's moves: the spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.snappy
    }

    /// Lines by one speaker sit together; a change of speaker is a new turn.
    static func gap(before line: QuestionsChat.Line, after previous: QuestionsChat.Line?) -> CGFloat {
        guard let previous else { return RDimension.space0 }
        return previous.speaker == line.speaker ? RSpace.item : RSpace.group
    }

    var body: some View {
        let lines = model.chatLines
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space0) {
                ForEach(Array(zip([nil] + lines, lines)), id: \.1.id) { previous, line in
                    row(line)
                        .padding(.top, Self.gap(before: line, after: previous))
                }
                if model.hasLineUnderChat {
                    VStack(alignment: .leading, spacing: RSpace.item) {
                        if model.isWritingReply {
                            Text(Self.thinkingLine)
                                .rText(.textMd)
                                .foregroundStyle(RColor.textLabel)
                                .rBlurReplace()
                                .accessibilityIdentifier("questions.replying")
                        }
                        notices
                    }
                    .padding(.top, RSpace.group)
                }
            }
            .padding(.horizontal, margin)
            .padding(.top, RDimension.space8)
            // the newest line rests clear of the soft edge above the composer, never inside its blur
            .padding(.bottom, RDimension.blurEdgeRamp)
            .frame(maxWidth: .infinity, minHeight: room, alignment: .topLeading)
            .animation(motion, value: lines.count)
            .animation(motion, value: model.isWritingReply)
            .animation(motion, value: model.offline)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
        } action: { _, height in
            room = max(0, height)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .accessibilityIdentifier("questions.chat")
    }

    @ViewBuilder
    private func row(_ line: QuestionsChat.Line) -> some View {
        switch line.speaker {
        case .retro:
            RRetroLine(lines: [.init(id: "\(line.id)", text: line.text)])
        case .person:
            RMessageBubble(text: line.text, delivery: model.isPending(line) ? .sending : .sent)
                .transition(.rBlurReplace(reduceMotion: reduceMotion))
        }
    }
}
