/// P.split.app: one group's share of the release route tables (`ReleaseRouteTableTests`). Each group owns
/// one file in this folder (`<Group>Routes.swift`): the routes it has been wired into, and the dark folder it
/// still fences. A wire bite edits only its group's file: it adds the group's routes to `root` / `launch` /
/// `flow` and empties `darkFolders`, quoting the founder's go in the PR body. `AllGroups.swift` takes the union
/// and is never edited.
protocol ApprovedRouteGroup {
    /// A short name for the group, used in failure messages.
    static var name: String { get }
    /// What the release root (`NewAppRoot.Screen`) may show for this group.
    static var root: Set<String> { get }
    /// Where the launch table (`FirstRunRoute`) may send a person for this group.
    static var launch: Set<String> { get }
    /// The steps the sample flow (`FlowStep`) may have for this group.
    static var flow: Set<String> { get }
    /// The folders (under `Retrospect/Retrospect`) whose screens are dark until this group's wiring PR.
    static var darkFolders: [String] { get }
}
