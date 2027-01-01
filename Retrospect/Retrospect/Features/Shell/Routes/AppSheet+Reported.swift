//
//  AppSheet+Reported.swift
//  Retrospect
//
//  Which sheets over the shell count as a page or a sheet in the closed list. It sits beside AppSheet because
//  the route table may only be named inside the shell's folders (AppRouteTableTests).
//

extension AppSheet {
    /// A sheet over the shell that is a page of its own: today's brief.
    var reportedPage: Platform.Diagnostics.Screen? {
        if case .brief = self {
            return .brief
        }
        return nil
    }

    /// A sheet over the shell that the closed list names as a sheet: the player.
    var reportedSheet: Platform.Diagnostics.Sheet? {
        if case .episode = self {
            return .player
        }
        return nil
    }
}
