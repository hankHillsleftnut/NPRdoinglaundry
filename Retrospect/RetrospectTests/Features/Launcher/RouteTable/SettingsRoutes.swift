/// Settings is mounted inside the journal's cover; no root, launch or flow route is added.
enum SettingsRoutes: ApprovedRouteGroup {
    static let name = "settings"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders: [String] = []
}
