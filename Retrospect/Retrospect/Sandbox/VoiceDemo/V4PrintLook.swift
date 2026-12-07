//
//  V4PrintLook.swift
//  Retro Demo (DEBUG only): D1 (6 Dec audit; 03 "Nothing is forced light ... it must not be the brightest thing on
//  screen"): in dark mode the prints and the episode card are white paper, forced light, the brightest thing on the
//  page. Three ways to fix it, and today's for comparison, chosen only by `-DemoPrint today|A|B|C` (default today,
//  until he picks). batch4-7dec/D1W1/NOTES §4, §6; D designed, O ours, M measured.
//  Nothing new moves: the print's arrival (opacity and a 12 rise over `V4Look.lineArrive`) is the same in every way.
//
#if DEBUG
import SwiftUI

enum V4PrintLook: String, CaseIterable {
    /// Today: white paper (#FDFCFA) in both modes, the thread's prints forced light.
    case today
    /// D1 A: in dark the paper is the raised surface (a dark mat), the words take the page's text colours, and the
    /// print gets a top light and the hairline. Light does not move.
    case mat = "A"
    /// D1 B: in dark the paper is dimmed (print.paper dark, #B9B4AB) and the ink stays dark. Light does not move.
    case dimmed = "B"
    /// D1 C (the recommendation): the print is the picture and a thin paper edge; the kind, title and why sit on the
    /// page under it, like an essay figure's caption. The paper is dimmed in dark. This one moves light too.
    case edge = "C"
    /// N38 ("why is there a frame around these? Like I don't want a frame ... The ready card ... I don't want frames
    /// around that"): no frame at all. A photo, a clip or the episode's art is the picture alone, at its own corner,
    /// with the words on the page under it (as C). The tiles' fanned prints lose their paper border; the ready
    /// card's picture runs to the card's edges. Cards that are only words keep their surface (A's dark mat in dark).
    case bare = "D"
    /// N44 ("the no frames was not a universal rule. It was just for that interaction"): D1 was the prints in dark,
    /// so the frame comes off in dark only (D's bare there) and light keeps its paper frame (A's light, today's).
    case bareInDark = "E"

    static let flag = "-DemoPrint"

    static let current = read(ProcessInfo.processInfo.arguments)

    /// The look a launch asked for; anything missing or unknown is today.
    static func read(_ args: [String]) -> V4PrintLook {
        // N25 ("the dark elements should be dark. The white elements should be white"): with 76 A and no D1 asked,
        // the session's paper is the dark mat in dark and white in light
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else {
            return V4Container.read(args) == .cards ? .mat : .today
        }
        let asked = args[index + 1].lowercased()
        return allCases.first { $0.rawValue.lowercased() == asked } ?? .today
    }

    /// N44: the look a print draws in this mode. E is D in dark and A (today's paper, light does not move) in light;
    /// every other look is itself.
    func resolved(dark: Bool) -> V4PrintLook {
        self == .bareInDark ? (dark ? .bare : .mat) : self
    }

    /// Today the thread's prints are drawn as if the phone were in light. No new way does that (03).
    var forcedLight: Bool {
        self == .today
    }

    /// D1 A: the dark mat has no edge of its own, so it carries the card's top light (S6: the hairline separates).
    var topLight: Bool {
        self == .mat || self == .bare
    }

    /// N38: false when a picture has no paper around it.
    var framed: Bool {
        self != .bare
    }

    /// D1 C: a print's words sit on the page when there is a picture to be the print (a photo, a clip, the
    /// episode's art). A print that is only words has nothing but its paper, so it keeps it.
    func wordsOnPage(_ show: V4Show) -> Bool {
        guard self == .edge || self == .bare, show.scene != nil else { return false }
        return show.kind == .image || show.kind == .clip || show.kind == .episode
    }

    /// The paper: a print's frame, a tile's fanned borders, the episode card.
    func paper(dark: Bool) -> Color {
        switch self {
        case .today: V4Look.paper
        case .mat, .bare, .bareInDark: dark ? V4Look.raised : V4Look.paper
        case .dimmed, .edge: dark ? V4Look.paperDim : V4Look.paper
        }
    }

    /// The colours of a print's three lines of words.
    struct Words: Equatable {
        let label: Color
        let title: Color
        let why: Color
    }

    /// The words' colours: on the page they are the page's text tokens (S7); on paper they follow the paper.
    func words(dark: Bool, onPage: Bool) -> Words {
        if onPage {
            return Words(label: V4Look.label, title: V4Look.text, why: RColor.textSecondary)
        }
        switch self {
        case .mat where dark, .bare where dark:
            return Words(label: V4Look.label, title: V4Look.text, why: V4Look.text)
        case .dimmed where dark, .edge where dark:
            return Words(label: V4Look.printLabelDim, title: V4Look.printInk, why: V4Look.printInk)
        default:
            return Words(label: V4Look.printLabel, title: V4Look.printInk, why: V4Look.printInk)
        }
    }

    /// The episode's play well: in dark, A and C set it in the control surface, so it is not a white disc on a dark
    /// page. A well over a picture stays white in every way (the picture is the bright thing under it), and B keeps
    /// the white well on its dimmed paper (NOTES §6 records that as B's weak point).
    func darkWell(dark: Bool, onPicture: Bool) -> Bool {
        // N26: in 76 A the well over a picture is dark in dark too, so no white control is left on a dark page
        dark && (self == .mat || self == .edge || self == .bare) && (!onPicture || V4Container.current == .cards)
    }
}

extension V4Look {
    // D1: the print family's new values (NOTES §4)
    /// S5: print.paper in dark, #B9B4AB (luma 180: dimmer than the page's text at 234, S1) (D).
    static let paperDim = Color(red: 0.725, green: 0.706, blue: 0.671) // literal-ok: the demo's palette, the prototype's token value #B9B4AB
    /// The kind label on the dimmed paper, #57544F (D).
    static let printLabelDim = Color(red: 0.341, green: 0.329, blue: 0.310) // literal-ok: the demo's palette, the prototype's token value #57544F
    /// A full print's paper edge and corner (F636: frame 6, radius 10) (O).
    static let printEdge: CGFloat = 6
    /// A marker print's edge and corner (O).
    static let markerEdge: CGFloat = 2
    static let markerRadius: CGFloat = 4
    /// D1 C: the episode's small print: a 3 edge on a 6 corner, so its picture keeps a 3 corner (D).
    static let episodeEdge: CGFloat = 3
    static let episodeRadius: CGFloat = 6
    /// The wash starts 28 above a print's foot, so it runs out from under the paper (O, F619).
    static let washTuck: CGFloat = 28
}

extension View {
    /// D1: a print's paper in the chosen look, with the hairline every print has (S6) and A's top light in dark.
    func v4Paper(_ radius: CGFloat, look: V4PrintLook, dark: Bool) -> some View {
        background(look.paper(dark: dark), in: RShape.rect(radius))
            .overlay(RShape.rect(radius).stroke(V4Look.strokeOuter, lineWidth: RDimension.sizeBorderHairline))
            .rBoxShadows(look.topLight && dark ? RElevation.boxShadowStrokeInnerTop : [], radius: radius)
    }
}
#endif
