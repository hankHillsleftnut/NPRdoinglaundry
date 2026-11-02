/// Podcasts: dark until its wiring PR adds its routes here and empties `darkFolders`.
enum PodcastsRoutes: ApprovedRouteGroup {
    static let name = "podcasts"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders = ["Features/Podcasts"]
}
