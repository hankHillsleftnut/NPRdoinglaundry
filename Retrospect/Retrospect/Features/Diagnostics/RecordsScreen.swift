//
//  RecordsScreen.swift
//  Which page is showing, recorded with the closed list's ids (`Platform.Diagnostics.Screen`). The same events go
//  in "send a report" and, while "help improve retro" is on, to `POST /v2/events` (contract 00 §5b), which is how
//  we see where people start and where they stop. An id only: never a title, never what a page holds.
//
//  One place for each surface, each naming the page it shows now (`recordsPage`):
//    the root        sign in, the update page (`NewAppRoot`)
//    the invite gate the gate, the waitlist, "you're in" (`InviteGateHost`)
//    the first run   which step is up (`LiveFirstRunHost`)
//    the shell       the tab, and the brief or the player over it (`LiveShellRoot`)
//    the journal     the entries drawer, an entry (`LiveJournalRoot`)
//    settings        itself (`LiveSettingsRoot`)
//
import SwiftUI

extension Platform.AppEnvironment {
    /// One page left, one shown, recorded in that order. The same page on both sides records nothing.
    func pageChanged(from old: Platform.Diagnostics.Screen? = nil, to new: Platform.Diagnostics.Screen? = nil) {
        guard old != new else { return }
        Task { [diagnostics] in
            if let old {
                await diagnostics.record(.event(.screenLeft(old)))
            }
            if let new {
                await diagnostics.record(.event(.screenShown(new)))
            }
        }
    }

    /// One sheet closed, one opened, recorded in that order.
    func sheetChanged(from old: Platform.Diagnostics.Sheet? = nil, to new: Platform.Diagnostics.Sheet? = nil) {
        guard old != new else { return }
        Task { [diagnostics] in
            if let old {
                await diagnostics.record(.event(.sheetClosed(old)))
            }
            if let new {
                await diagnostics.record(.event(.sheetOpened(new)))
            }
        }
    }
}

// MARK: - What each surface is showing

extension NewAppRoot.Screen {
    /// The root's own pages. The gate, the first run and the shell say what they show themselves; blank, locked,
    /// paused and the store's retry page have nothing to count.
    var reported: Platform.Diagnostics.Screen? {
        switch self {
        case .signIn: .signIn
        case .updateRequired: .updateRequired
        // every other page: reported by its own surface, or nothing to count. A default on purpose, so a page
        // added to the root later (the consent branches add one) compiles and is simply not counted yet.
        default: nil
        }
    }
}

extension InviteModel {
    /// The gate, told apart: "you're in" once the ticket is torn, the waitlist while its sheet is up or joined.
    var reported: Platform.Diagnostics.Screen {
        if phase == .youreIn {
            return .youreIn
        }
        return waitlist == .closed ? .inviteGate : .waitlist
    }
}

extension LiveFirstRunHost.Step {
    /// The step as the closed list names it: `first_run.` and the step's name in snake case. A step the list does
    /// not know yet (one added later) is still the first run.
    var reported: Platform.Diagnostics.Screen {
        Platform.Diagnostics.Screen(rawValue: "first_run." + Self.snakeCase(rawValue)) ?? .firstRun
    }

    /// `questionsRest` as `questions_rest`.
    static func snakeCase(_ name: String) -> String {
        name.reduce(into: "") { result, character in
            if character.isUppercase {
                result += "_" + character.lowercased()
            } else {
                result.append(character)
            }
        }
    }
}

extension RTab {
    /// The tab as the closed list names it.
    var reported: Platform.Diagnostics.Screen {
        switch self {
        case .journal: .journal
        case .podcasts: .podcasts
        case .goals: .goals
        case .you: .you
        }
    }
}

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

// MARK: - The modifiers

/// Records the page a surface shows now: shown when it appears or changes, left when it changes or the surface goes.
/// nil is "nothing of mine to count" (a canvas, a page another surface reports).
private struct RecordsPage: ViewModifier {
    let page: Platform.Diagnostics.Screen?
    /// Optional: previews and sample pages have no platform and record nothing.
    @Environment(Platform.AppEnvironment.self) private var platform: Platform.AppEnvironment?

    func body(content: Content) -> some View {
        content
            .onChange(of: page, initial: true) { old, new in
                platform?.pageChanged(from: old == new ? nil : old, to: new)
            }
            .onDisappear { platform?.pageChanged(from: page) }
    }
}

/// Records a sheet that the closed list names as it opens and closes.
private struct RecordsSheet: ViewModifier {
    let sheet: Platform.Diagnostics.Sheet?
    @Environment(Platform.AppEnvironment.self) private var platform: Platform.AppEnvironment?

    func body(content: Content) -> some View {
        content
            .onChange(of: sheet, initial: true) { old, new in
                platform?.sheetChanged(from: old == new ? nil : old, to: new)
            }
            .onDisappear { platform?.sheetChanged(from: sheet) }
    }
}

extension View {
    /// Records the page this surface shows now, by id; nil records nothing.
    func recordsPage(_ page: Platform.Diagnostics.Screen?) -> some View {
        modifier(RecordsPage(page: page))
    }

    /// Records this page as shown when it appears and as left when it goes.
    func recordsScreen(_ screen: Platform.Diagnostics.Screen) -> some View {
        recordsPage(screen)
    }
}

/// The shell: the tab that is up, and over it the brief (a page) or the player (a sheet). A leaf of its own in the
/// shell's background, so a sheet rising rebuilds this and not the shell (as `SessionSoundsProbe` does, F382).
struct ShellPageProbe: View {
    let model: ShellModel

    var body: some View {
        Color.clear
            .recordsPage(model.selection.reported)
            .recordsPage(model.sheet?.reportedPage)
            .modifier(RecordsSheet(sheet: model.sheet?.reportedSheet))
            .accessibilityHidden(true)
    }
}
