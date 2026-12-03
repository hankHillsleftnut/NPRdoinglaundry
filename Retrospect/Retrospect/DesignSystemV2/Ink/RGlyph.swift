//
//  RGlyph.swift
//  The ink icon set (52 drawings, PLAN.md §2; the 52nd is the dreaming feather, F374), and the one table that maps the SF Symbol names the app
//  passes to RSymbol onto them (PLAN.md §3, "the swap"). An SF name with no ink drawing stays an SF Symbol;
//  RGlyphTableTests holds every name a live or staged screen uses to the table, so none is missed silently.
//
import SwiftUI

/// One ink drawing. The raw value is its name in the ink engine and in RInkStills.bin.
enum RGlyph: String, CaseIterable {
    // playback
    case play, pause, retry, more, chapters, download
    case skipBack15 = "skip-back-15", skipForward15 = "skip-forward-15", skipForward30 = "skip-forward-30"
    case thumbsUp = "thumbs-up", thumbsDown = "thumbs-down"
    // moving around
    case chevronDown = "chevron-down", chevronLeft = "chevron-left", chevronRight = "chevron-right"
    case chevronUpDown = "chevron-up-down", arrowRight = "arrow-right"
    case drawer, share, signOut = "sign-out", external, sliders
    // talking and writing
    case mic, micOff = "mic-off", send, check, close, search, add, correct, keyboard, guess
    // status
    case offline, alert, tray
    // tabs
    case journal, podcasts, goals, you
    // labels, sources and marks
    case lock, brief, calendar, heart, document, envelope, copy, sources, music, video, link, report, shake
    // dreaming (F374): the feather that writes while the first episode is made; it has no SF name, the dot asks for it
    case feather

    /// The ink drawing for an SF Symbol name the app uses, or nil to keep the SF Symbol.
    init?(symbol: String) {
        guard let glyph = Self.bySymbol[symbol] else { return nil }
        self = glyph
    }

    /// INVENTORY.md §1 and §5A: every SF name in live and staged screens, onto its drawing.
    static let bySymbol: [String: RGlyph] = [
        "play.fill": .play, "play": .play, "pause.fill": .pause, "pause": .pause,
        "arrow.clockwise": .retry, "ellipsis": .more, "list.bullet": .chapters,
        "arrow.down.circle": .download, "arrow.down.to.line": .download,
        "gobackward.15": .skipBack15, "goforward.15": .skipForward15, "goforward.30": .skipForward30,
        "hand.thumbsup": .thumbsUp, "hand.thumbsdown": .thumbsDown,
        "chevron.down": .chevronDown, "chevron.left": .chevronLeft, "chevron.right": .chevronRight,
        "chevron.up.chevron.down": .chevronUpDown, "arrow.right": .arrowRight,
        "sidebar.left": .drawer, "square.and.arrow.up": .share, "rectangle.portrait.and.arrow.right": .signOut,
        "arrow.up.right": .external, "slider.horizontal.3": .sliders,
        "mic": .mic, "mic.fill": .mic, "mic.slash": .micOff, "arrow.up": .send, "checkmark": .check,
        "xmark": .close, "magnifyingglass": .search, "plus": .add, "text.bubble": .correct,
        "keyboard": .keyboard, "sparkles": .guess,
        "wifi.slash": .offline, "exclamationmark.circle": .alert, "tray": .tray,
        "text.page": .journal, "dot.radiowaves.left.and.right": .podcasts, "target": .goals,
        "point.3.connected.trianglepath.dotted": .you,
        "lock": .lock, "sun.horizon": .brief, "calendar": .calendar, "heart": .heart, "doc.text": .document,
        "envelope": .envelope, "doc.on.doc": .copy, "circle.grid.2x2": .sources, "music.note": .music,
        "play.rectangle": .video, "link": .link, "paperplane": .report, "iphone.radiowaves.left.and.right": .shake,
    ]
}

extension DesignV2 {
    /// The switch for the ink icons (PLAN.md §3): on in Debug and TestFlight, off in the App Store build until
    /// the founder's phone test of the batch. `-inkIcons NO` at launch (the `inkIcons` default) turns it off,
    /// so one build shows old and new.
    static let inkIcons: Bool = {
        #if DEBUG
        return inkIconsEnabled(debug: true, testFlight: false, override: UserDefaults.standard.object(forKey: "inkIcons") as? Bool)
        #else
        let testFlight = Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        let forced = testFlight ? UserDefaults.standard.object(forKey: "inkIcons") as? Bool : nil
        return inkIconsEnabled(debug: false, testFlight: testFlight, override: forced)
        #endif
    }()

    /// Launch overrides belong to Debug and TestFlight; App Store always follows its closed gate.
    static func inkIconsEnabled(debug: Bool, testFlight: Bool, override: Bool?) -> Bool {
        (debug || testFlight) && (override ?? true)
    }
}

/// A status glyph on a line of text, sized and grown with the text (Dynamic Type) and sitting on its
/// baseline: "waiting to send", "not sent", the offline lines (INVENTORY: the three text-relative glyphs).
struct RInlineGlyph: View {
    let symbol: String
    var tint: Color = RColor.iconMuted
    /// Play the glyph's arrival once as it appears (the offline lines: the slash is written through the Wi-Fi).
    var arrives = false

    @ScaledMetric(relativeTo: .footnote) private var side: CGFloat = RDimension.sizeIconCheck

    var body: some View {
        if DesignV2.inkIcons, let glyph = RGlyph(symbol: symbol) {
            RIcon(glyph, size: side, tint: tint, arrives: arrives)
                // its middle on the middle of the capitals
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + $0.height * RInkMetrics.inlineLift }
        } else {
            Image(systemName: symbol)
                .imageScale(.small)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - An icon beside a line of text (F364)

/// Puts a fixed-size icon on a line of text: in a first-baseline row its middle sits on the middle of the
/// line's capitals, so it reads level with the words and stays beside the first line when they wrap
/// (F364, founder 16 Nov: the mark "is like not on the same horizontal line that the text is").
private struct ROnFirstLine: ViewModifier {
    let style: RTextStyle
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let lift = style.scaledSize(at: dynamicTypeSize) * RInkMetrics.capMiddle
        content.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + lift }
    }
}

extension RInkMetrics {
    /// The middle of the capitals above the baseline, as a share of the type size (Geist's capitals are 0.71 em).
    static let capMiddle: CGFloat = 0.355
}

extension View {
    /// For an icon in an `HStack(alignment: .firstTextBaseline)` beside text set in `style`.
    func rOnFirstLine(of style: RTextStyle) -> some View {
        modifier(ROnFirstLine(style: style))
    }
}
