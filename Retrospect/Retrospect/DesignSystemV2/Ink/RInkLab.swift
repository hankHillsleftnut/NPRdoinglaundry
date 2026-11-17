//
//  RInkLab.swift
//  Design lab page "ink" (-DesignLab -DesignLabPage ink): every ink icon at rest, at each size and weight,
//  light and dark; a live tab bar and transport to tap; and the film strips. `-InkTrack <icon/track>`
//  lays one track out frame by frame at 120 fps, drawn by the app's own shader at the icon's real size,
//  light above dark, so a simulator screenshot is that track's strip. `-InkTabs 1` cycles the tab bar on
//  its own, for a recording. `-InkCompare feather,mic,journal,send,heart` sets the named icons side by side
//  (F374), large and at 24 pt, in light, in dark and in white on the dreaming dot's blue.
//
#if DEBUG
import SwiftUI

struct RInkLab: View {
    private static let asked = UserDefaults.standard.string(forKey: "InkTrack")
    private static let cyclesTabs = UserDefaults.standard.bool(forKey: "InkTabs")
    private static let compared = (UserDefaults.standard.string(forKey: "InkCompare") ?? "")
        .split(separator: ",").compactMap { RGlyph(rawValue: String($0)) }

    var body: some View {
        if let asked = Self.asked, let track = RInkStore.track(asked) {
            RInkStrip(track: track)
        } else if !Self.compared.isEmpty {
            RInkCompare(glyphs: Self.compared)
        } else if Self.cyclesTabs {
            RInkTabCycle()
        } else {
            RInkSheet()
        }
    }
}

/// Every icon still, at the sizes the app uses, then a live bar and transport.
private struct RInkSheet: View {
    @State private var tab = RTab.journal
    @State private var playing = false
    @State private var muted = false
    @State private var taps = 0

    private let sizes: [CGFloat] = [
        RDimension.sizeIconCheck, RDimension.sizeIconSmall, RDimension.sizeIconInWell,
        RDimension.sizeIconDefault, RDimension.sizeTabIcon, RDimension.sizeIconLarge,
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space6) {
                Text("tap them").rText(.labelMedium).foregroundStyle(RColor.textSecondary)
                HStack(spacing: RDimension.space6) {
                    Button { playing.toggle() } label: { RIcon(playing ? .pause : .play, size: RDimension.sizePlayerPlayIcon) }
                    Button { muted.toggle() } label: { RIcon(muted ? .micOff : .mic, size: RDimension.sizePlayerPlayIcon, ambient: !muted) }
                    Button { taps += 1 } label: { RIcon(.skipForward30, size: RDimension.sizePlayerSkipIcon, act: taps) }
                    Button { taps += 1 } label: { RIcon(.more, size: RDimension.sizePlayerSkipIcon, act: taps) }
                }
                .buttonStyle(.plain)
                RTabBar(selection: $tab)
                ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                    sheet.padding(RDimension.space4).background(RColor.backgroundCanvas).environment(\.colorScheme, scheme)
                }
            }
            .padding(RDimension.spaceScreenMargin)
        }
        .background(RColor.backgroundCanvas)
    }

    private var sheet: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDimension.space2), count: sizes.count), spacing: RDimension.space2) {
            ForEach(RGlyph.allCases, id: \.self) { glyph in
                ForEach(sizes, id: \.self) { size in
                    RIcon(glyph, size: size, tint: RColor.iconDefault)
                }
            }
        }
    }
}

/// A few icons side by side through the app's own ink drawing, for a still: large, then at 24 pt.
private struct RInkCompare: View {
    let glyphs: [RGlyph]

    var body: some View {
        VStack(spacing: RDimension.space0) {
            row(tint: RColor.iconDefault).background(RColor.backgroundCanvas).environment(\.colorScheme, .light)
            row(tint: RColor.iconDefault).background(RColor.backgroundCanvas).environment(\.colorScheme, .dark)
            row(tint: RColor.glowPrimaryForeground).background(RColor.glowPrimaryGradientBottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RColor.backgroundCanvas)
    }

    private func row(tint: Color) -> some View {
        VStack(spacing: RDimension.space4) {
            HStack(spacing: RDimension.space3) {
                ForEach(glyphs, id: \.self) { RIcon($0, size: RDimension.space16, tint: tint) }
            }
            HStack(spacing: RDimension.space3) {
                ForEach(glyphs, id: \.self) { glyph in
                    RIcon(glyph, size: RDimension.space6, tint: tint).frame(width: RDimension.space16)
                }
            }
        }
        .padding(.vertical, RDimension.space6)
        .frame(maxWidth: .infinity)
    }
}

/// One track, every 120 fps frame, at the icon's size in the app; light then dark; the last cell is the still.
struct RInkStrip: View {
    let track: RInkTrack

    private var size: CGFloat {
        switch track.icon {
        case "journal", "podcasts", "goals", "you": RDimension.sizeTabIcon
        case "play", "pause": RDimension.sizePlayerPlayIcon
        case "skip-back-15", "skip-forward-15", "skip-forward-30", "more": RDimension.sizePlayerSkipIcon
        case "lock": RDimension.sizeIconLarge * RInkMetrics.lockScale
        default: RDimension.sizeIconDefault
        }
    }

    var body: some View {
        let times = RInkPlayer.filmProgress(track)
        VStack(alignment: .leading, spacing: RDimension.space2) {
            Text("\(track.name) · \(track.kind) · \(times.count) frames at 120 fps · \(Int(size)) pt")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(RColor.textPrimary)
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                let cell = GridItem(.fixed(size + RDimension.space3), spacing: RDimension.space1)
                LazyVGrid(columns: Array(repeating: cell, count: 8), spacing: RDimension.space1) {
                    ForEach(Array(times.enumerated()), id: \.offset) { index, progress in
                        VStack(spacing: RDimension.space0) {
                            RInkFrame(track: track, progress: progress, size: size)
                            Text("\(index)").font(.system(.caption2, design: .monospaced)).foregroundStyle(RColor.textLabel)
                        }
                    }
                    RInkFrame(track: track, progress: nil, size: size)
                }
                .padding(RDimension.space2)
                .background(RColor.backgroundCanvas)
                .environment(\.colorScheme, scheme)
            }
        }
        .padding(RDimension.space2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RColor.backgroundCanvas)
    }
}

/// One frame of a track through the shader, or (progress nil) the still it rests at, the path RIcon draws.
private struct RInkFrame: View {
    let track: RInkTrack
    let progress: Double?
    let size: CGFloat

    var body: some View {
        if let progress {
            RIcon(RGlyph(rawValue: track.icon) ?? .play, size: size, tint: RColor.iconDefault, filmFrame: (track, progress))
        } else {
            let rest = track.kind == .pair ? (track.to ?? track.icon) : track.icon
            RIcon(RGlyph(rawValue: rest) ?? .play, size: size, tint: RColor.iconDefault, weight: track.kind == .select ? .selected : .regular)
        }
    }
}

/// The tab bar changing tab by itself every 0.9 s, light then dark, for a recording.
private struct RInkTabCycle: View {
    @State private var tab = RTab.journal
    @State private var dark = false

    var body: some View {
        VStack {
            Spacer()
            RTabBar(selection: $tab)
                .padding(.vertical, RDimension.space4)
        }
        .background(RColor.backgroundCanvas)
        .environment(\.colorScheme, dark ? .dark : .light)
        .task {
            let order: [RTab] = [.podcasts, .goals, .you, .journal]
            for round in 0 ..< 2 {
                dark = round == 1
                for next in order {
                    try? await Task.sleep(for: .milliseconds(900))
                    tab = next
                }
            }
        }
    }
}
#endif
