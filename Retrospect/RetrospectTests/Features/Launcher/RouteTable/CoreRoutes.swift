/// The core 12 and the screens built before V2: the routes the release app reached before any group was wired.
/// The core lane adds flow steps one PR at a time; a V2 route belongs in its group's file, not here.
enum CoreRoutes: ApprovedRouteGroup {
    static let name = "core"

    /// What the release root may show: PI0/AC-1, PI1/PI2, paused, the store retry, the first run's questions
    /// (ON-3–9, FR.b1.root: founder go 28 Oct, DECISIONS.md "start the real work"), JR-1 and PX.
    static let root: Set<String> = [
        "blank", "locked", "PI0", "PI1-PI2", "paused", "storeFailed", "ON-3-9", "ON-5", "JR-1", "PX",
    ]

    /// Where the launch table may send a person (ON-3-9 between "begin" and JR-1: FR.b1.root, founder go 28 Oct).
    static let launch: Set<String> = ["blank", "PI0", "PI1", "PI2", "paused", "ON-3-9", "JR-1"]

    /// The core 12, splash to first home (SCREEN-MAP §1 first run): the only steps the sample flow may have.
    /// `questionsRest` is no new screen: it is ON-3–9 again, its second half, after privacy and connect
    /// (founder, 14 Nov, changes-14nov.md 44, F150: "privacy and connect halfway through the questions").
    static let flow: Set<String> = [
        "splash", "inviteGate", "youreIn", "questions", "privacy", "connect", "questionsRest", "gettingReady", "tease",
        "paywall", "firstHome",
    ]

    /// The core screens were never dark.
    static let darkFolders: [String] = []
}
