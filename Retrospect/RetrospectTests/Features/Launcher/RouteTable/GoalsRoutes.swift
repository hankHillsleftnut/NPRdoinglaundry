/// GL.mount, R1 (Q-G, 3 Nov): the goals tab mounts in the shell's root, with no new route.
enum GoalsRoutes: ApprovedRouteGroup {
    static let name = "goals"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders: [String] = []
}
