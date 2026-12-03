//
//  ShellNeighbours.swift
//  F568: the pages beside the one up are built while the app is quiet, not on the first frame of a swipe to them.
//  A page used to be built the moment a finger began to pull it in, so the first swipe to each page opened with a
//  long frame (the whole page made and laid out under the finger). Now, a moment after a page comes to rest with no
//  finger down and nothing scrolling, its neighbours are built one at a time and kept, as a visited tab is; a swipe that starts before
//  then still builds what it needs, as before. A built page that is not shown does no work of its own (each page
//  loads and plays on `ShellTabContext.isShown`).
//
import SwiftUI
import UIKit

struct ShellNeighbours: ViewModifier {
    let model: ShellModel
    let arbiter: ShellSwipeArbiter
    let motion: ShellMotion
    /// A still holds the strip, or the keyboard is up: nothing is built.
    let busy: Bool

    /// How long the page up has been at rest, with no finger down, before a neighbour is built.
    static let quiet: Duration = .seconds(1) // literal-ok: a second of rest, not a motion token

    /// The neighbours of the page up that are not built yet, the next page first (the likelier swipe).
    static func unbuilt(selection: RTab, strip: [RTab], visited: Set<RTab>) -> [RTab] {
        guard let here = strip.firstIndex(of: selection) else { return [] }
        return [here + 1, here - 1].filter(strip.indices.contains).map { strip[$0] }.filter { !visited.contains($0) }
    }

    private struct Rest: Equatable {
        var selection: RTab
        var busy: Bool
    }

    /// Whether the app is quiet enough to build a page: no finger on the shell, and no scroll view tracking a finger or
    /// still coasting after one. The main run loop is in its tracking mode for both, whichever scroll view it is, so a
    /// flick that is still slowing down and a scroll the system took from the shell's own gesture are both seen.
    static func isQuiet(touching: Bool, mode: RunLoop.Mode?) -> Bool {
        !touching && mode?.rawValue != RunLoop.Mode.tracking.rawValue
    }

    func body(content: Content) -> some View {
        // a swipe or a turn under way: nothing is built until the pages are at rest
        let busy = busy || motion.turning
        return content.task(id: Rest(selection: model.selection, busy: busy)) {
            guard !busy else { return }
            for tab in Self.unbuilt(selection: model.selection, strip: model.strip, visited: model.visited) {
                repeat {
                    do { try await Task.sleep(for: Self.quiet) } catch { return }
                } while !Self.isQuiet(touching: arbiter.isTouching, mode: RunLoop.main.currentMode)
                model.prepare(tab)
            }
        }
    }
}
