/// The shell (tab bar, top bar, drawer host): lit by FR.b7b.shell (Q-G, 2 Nov, release R1). The release root
/// shows `.journal` as the tab shell, which is still the root's `JR-1` route.
enum ShellRoutes: ApprovedRouteGroup {
    static let name = "shell"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders: [String] = []
}
