//
//  BriefItems.swift
//  V2.journal J3: JR-2's one-screen parts (components-gap §3: they stay in the feature).
//  `BriefReading` is the brief as plain reading text (F312, replacing the raised "playing now" card and the
//  "next" rows). `BriefQuietLine` is the quiet day's line and note (GSN-0).
//
import SwiftUI

extension RTextStyle {
    /// The quiet day's line (GSN-0: the ink card face at --text-2xl, tracking card, leading tight).
    static let inkBriefQuiet = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSize2xl,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: 1.1,
        relativeTo: .title
    )
}

/// F312: the brief as reading text, the way the player sheet reads an episode (P.lyrics, #396): every part in
/// the transcript's face, the part being read bright (`text.primary`) and the others faint (`text.disabled`);
/// with no part being read, all of them rest readable (`text.secondary`). No card and no header: only words.
/// The column follows the voice, the part being read a third of the way down.
struct BriefReading: View {
    let parts: [BriefSheetContent.Part]
    /// The part being read; nil lights none.
    let current: Int?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What a part wears (#396's `LyricsLook.Ink`).
    enum Ink: Equatable {
        case playing, around, resting

        var color: Color {
            switch self {
            case .playing: RColor.textPrimary
            case .around: RColor.textDisabled
            case .resting: RColor.textSecondary
            }
        }
    }

    static func ink(part: Int, current: Int?) -> Ink {
        guard let current else { return .resting }
        return part == current ? .playing : .around
    }

    /// Where the part being read lands: a third of the way down (#396's follow anchor).
    static let followAnchor = UnitPoint(x: 0.5, y: 1.0 / 3.0) // literal-ok: a third of the way down (3B)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space6) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        let ink = Self.ink(part: index, current: current)
                        Text(verbatim: part.text)
                            .rText(.transcriptLine)
                            .foregroundStyle(ink.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .animation(RMotion.standard(RNumber.motionDurationFast), value: ink)
                            .accessibilityValue(ink == .playing ? "being read" : "")
                            .accessibilityIdentifier("brief.part.\(index + 1)")
                            .id(index)
                    }
                }
                .padding(.vertical, RDimension.space6)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            // F244: the sheet's own soft edges, on its surface
            .rInsetEdges()
            // F346: a drag on the words scrolls them; anywhere else on the card it pulls the card down
            .rSheetWords()
            // from the moment the sheet opens: a brief opened mid-way shows the part being read
            .onChange(of: current, initial: true) { _, part in
                guard let part else { return }
                withAnimation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationTranscriptFollow)) {
                    proxy.scrollTo(part, anchor: Self.followAnchor)
                }
            }
        }
        .accessibilityIdentifier("brief.reading")
    }
}

/// The quiet day: one inky line and how short today's brief is, centred in the sheet's open space.
struct BriefQuietLine: View {
    let line: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            Text(line)
                .rText(.inkBriefQuiet)
                .foregroundStyle(RColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(note)
                .rText(.metaLine)
                .foregroundStyle(RColor.textLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("brief.quiet")
    }
}
