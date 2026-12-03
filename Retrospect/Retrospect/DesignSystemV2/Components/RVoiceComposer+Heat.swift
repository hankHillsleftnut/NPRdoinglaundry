//
//  RVoiceComposer+Heat.swift
//  F576 (founder, 3 Dec): the journal's box listens its own way. Its mic is an invitation at rest. While it
//  listens there are no bars and no "listening…": a row of small squares in the heat map's colours leaves the
//  mic (RVoiceHeat.swift), where the placeholder was, and the words land in the box above it as they are
//  heard. The big glow stays off, so the row is the one lit thing on the page (COMPONENT-TREATMENTS: one lit
//  object). Stopping keeps the words in the field, beside the lit send. Every other host keeps the bars.
//
import SwiftUI

extension RVoiceComposer {
    struct Heat: Equatable {
        /// Everything that will be in the field when listening stops: what was typed, then what has been heard.
        var words: String
        /// The colours, coolest first. The one place to swap them.
        var palette = RVoiceHeatPalette.heatMap
        /// The F257 glow behind the box as well. Off: the journal stays calm and the row is the one lit thing.
        var glow = false
    }

    /// The journal's spoken message: the words land in the box as they are heard, the heat row follows `level`
    /// (read live each frame), and stopping keeps the words in the field.
    func journalVoice(words: String, level: @escaping () -> Double?) -> Self {
        var composer = self
        composer.keepsAnswer = true
        composer.levelSource = level
        composer.heat = Heat(words: words)
        return composer
    }

    /// The glow behind the bar: while listening, unless the host's heat row is the light.
    static func glows(mode: Mode, heat: Heat?) -> Bool {
        mode == .listening && (heat?.glow ?? true)
    }

    /// The most lines of heard words the box shows; older words leave at the top.
    static let heardLines = 4

    /// What VoiceOver reads for the listening box: the state, then the words so far.
    static func heardLabel(words: String) -> String {
        words.isEmpty ? String(localized: "listening") : String(localized: "listening. so far: \(words)")
    }
}

/// The journal's listening box. The heat row sits where the placeholder was, level with the mic it leaves; once
/// there are words they land above it and the box grows to hold them.
struct RVoiceHeatContent: View {
    let heat: RVoiceComposer.Heat
    /// The live level, 0…1, read once a frame by the row; nil rests it.
    let level: (() -> Double?)?
    /// The field's own top inset, so the words start where typed words do.
    let textInset: CGFloat
    /// The bar's height at rest: the row's storey, so the squares sit on the mic's centre line.
    let restHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            if !heat.words.isEmpty {
                Text(heat.words)
                    .rText(.composerText)
                    .foregroundStyle(RColor.textPrimary)
                    .lineLimit(RVoiceComposer.heardLines)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, textInset)
                    // the row's storey is as tall as the bar at rest: this brings the words close over the squares
                    .padding(.bottom, -RDimension.space3)
                    .rBlurReplace()
            }
            RVoiceHeatRow(level: level ?? { nil }, palette: heat.palette)
                .frame(minHeight: restHeight)
        }
        .animation(reduceMotion ? nil : RMotion.snappy, value: heat.words)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RVoiceComposer.heardLabel(words: heat.words))
        .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
    }
}
