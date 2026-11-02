/// Settings (and settings · trust): dark until its wiring PR adds its routes here and empties `darkFolders`.
enum SettingsRoutes: ApprovedRouteGroup {
    static let name = "settings"
    static let root: Set<String> = []
    static let launch: Set<String> = []
    static let flow: Set<String> = []
    static let darkFolders = ["Features/Settings"]
}
