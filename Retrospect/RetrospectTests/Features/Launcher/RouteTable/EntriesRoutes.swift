/// The journal's V2 screens: JR-2 today's brief (`Entries/Brief`), JR-3 all entries (`Entries/Drawer`),
/// JR-4 one entry (`Entries/Entry`). JR-1 stays in `Features/Journal` (core). Dark until the group's wiring PR
/// adds its routes here and empties `darkFolders`.
enum EntriesRoutes: ApprovedRouteGroup {
    static let name = "entries"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders = ["Features/Entries"]
}
