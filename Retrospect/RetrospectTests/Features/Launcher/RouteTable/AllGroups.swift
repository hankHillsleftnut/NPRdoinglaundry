/// P.split.app: the union of every group's route file. Every planned group is already listed, so a wire
/// bite edits only its own `<Group>Routes.swift` and never this file. `ReleaseRouteTableTests` reads these.
enum ApprovedRouteGroups {
    /// Every group, core first, then V2 in the plan's lane order (plan-v2.md §3).
    static let all: [any ApprovedRouteGroup.Type] = [
        CoreRoutes.self,
        ShellRoutes.self,
        EntriesRoutes.self,
        PodcastsRoutes.self,
        YouRoutes.self,
        SettingsRoutes.self,
        GoalsRoutes.self,
        OutsideRoutes.self,
    ]

    static var approvedRoot: Set<String> {
        all.reduce(into: []) { $0.formUnion($1.root) }
    }

    static var approvedLaunch: Set<String> {
        all.reduce(into: []) { $0.formUnion($1.launch) }
    }

    static var approvedFlow: Set<String> {
        all.reduce(into: []) { $0.formUnion($1.flow) }
    }

    /// In group order; `RouteTableSplitTests` holds every folder to one group.
    static var darkFolders: [String] {
        // a closure, not `\.darkFolders`: a key path to a static member on `any ApprovedRouteGroup.Type`
        // crashes SILGen (CI run 41523111313)
        all.flatMap { $0.darkFolders }
    }
}
