/// Goals: dark until its wiring PR adds its routes here and empties `darkFolders`.
enum GoalsRoutes: ApprovedRouteGroup {
    static let name = "goals"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders = ["Features/Goals"]
}
