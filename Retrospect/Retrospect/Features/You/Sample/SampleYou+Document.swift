//
//  SampleYou+Document.swift
//  V2.you: documents as sources (YO-3, change 23), written the way they really arrive: a markdown export
//  with headings, lists, task boxes, strong and emphasis, a link, an image reference and a table, and a
//  long one for scrolling. Made-up words about a made-up move; nothing here is anyone's data.
//  Sandbox (founder 27 Oct): debug builds only, never in the product.
//
import Foundation

#if DEBUG
extension SampleYou {
    /// Every mark the page has to read, once.
    static let moveNotesText = """
    # Notes before the move

    Write one line for each room using "[room] plan". **Nothing** goes in the van until it has a label.

    ## Kitchen

    - [x] wrap the *good* knives
    - [ ] kettle, last thing in, first thing out
    - the spice rack travels in the car
      - upright, with the `fragile` tape

    ## Friday

    1. Keys at 9 from the agent ([directions](https://example.com/linden-street))
    2. Movers 9 to 1
    3. Read the meter before anything is plugged in

    > "The light in the front room is the whole reason." From the second viewing.

    ![][image1]

    | room | boxes |
    | --- | --- |
    | kitchen | 11 |
    | front room | 7 |

    ---

    #### Left to decide

    Whether the desk fits under the window, and who gets the []() blue chair.

    [image1]: <data:image/png;base64,AAAA>
    """

    static let moveNotes = Flows.SourceEntry(
        id: "doc-move-notes",
        words: moveNotesText,
        meta: "doc · mar 2025",
        read: true,
        supports: [],
        title: "Notes before the move"
    )

    private static let longLine = "The boxes came in from the hall one at a time, and each one had a room written on its side. "

    /// A long document: sixty sections, about 9,000 words.
    static let longDocument = Flows.SourceEntry(
        id: "doc-long",
        words: (1 ... 60).map { section in
            "## Week \(section)\n\n" + (1 ... 5).map { paragraph in
                "Week \(section), note \(paragraph). " + String(repeating: longLine, count: 3)
            }.joined(separator: "\n\n") + "\n\n- [x] unpacked\n- [ ] put away"
        }.joined(separator: "\n\n"),
        meta: "doc · apr 2025",
        read: true,
        supports: [],
        title: "A year of unpacking"
    )

    static let documents: [Flows.SourceEntry] = [tenancy, moveNotes, longDocument]
}
#endif
