/// The shell (tab bar, top bar, drawer host): dark until its wiring PR adds its routes here and empties
/// `darkFolders`.
enum ShellRoutes: ApprovedRouteGroup {
    static let name = "shell"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders = ["Features/Shell"]
}
