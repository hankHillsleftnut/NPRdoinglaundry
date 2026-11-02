/// Outside the app (widgets, notifications, share): dark until its wiring PR adds its routes here and empties
/// `darkFolders`.
enum OutsideRoutes: ApprovedRouteGroup {
    static let name = "outside the app"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders = ["Features/Outside"]
}
