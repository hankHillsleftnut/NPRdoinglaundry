//
//  ShellNeighbours.swift
//  F568: the pages beside the one up are built while the app is quiet, not on the first frame of a swipe to them.
//  A page used to be built the moment a finger began to pull it in, so the first swipe to each page opened with a
//  long frame (the whole page made and laid out under the finger). Now, a moment after a page comes to rest with no
//  finger down, its neighbours are built one at a time and kept, as a visited tab is; a swipe that starts before
//  then still builds what it needs, as before. A built page that is not shown does no work of its own (each page
//  loads and plays on `ShellTabContext.isShown`).
//
import SwiftUI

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

    func body(content: Content) -> some View {
        // a swipe or a turn under way: nothing is built until the pages are at rest
        let busy = busy || motion.turning
        return content.task(id: Rest(selection: model.selection, busy: busy)) {
            guard !busy else { return }
            for tab in Self.unbuilt(selection: model.selection, strip: model.strip, visited: model.visited) {
                repeat {
                    do { try await Task.sleep(for: Self.quiet) } catch { return }
                } while arbiter.isTouching
                model.prepare(tab)
            }
        }
    }
}
