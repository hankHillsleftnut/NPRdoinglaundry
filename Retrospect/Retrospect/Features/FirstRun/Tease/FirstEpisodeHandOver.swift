//
//  FirstEpisodeHandOver.swift
//  Change 49 (F154, F223): the first episode's player and the paywall's mini player are one object. When the
//  tease ends the sheet collapses up into the mini player at the top and pulls the paywall up behind it, as one
//  move on a slower sheet spring with no overshoot; it lands a little low and springs up to rest on `pop` (so its
//  overshoot stays under the status bar), with a soft haptic on the settle. Reduce Motion: a short cross-fade.
//
import SwiftUI

enum FirstEpisodeHandOver {
    /// The matched-geometry id the sheet and the mini player share.
    static let id = "firstEpisode.player"
    /// The collapse: the sheet's spring, slower, critically damped.
    static let collapseResponse = RNumber.motionSpringSheetResponse * 1.4 // literal-ok: F223 slower than the sheet
    static let collapseDamping = 1.0 // literal-ok: no overshoot on the way up
    static var collapse: Animation {
        RMotion.released(response: collapseResponse, damping: collapseDamping, velocity: 0)
    }

    /// How far below its place the paywall lands before it springs up to rest.
    static let landing = RDimension.space4

    static func landing(reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 0 : landing
    }

    /// Whether the paywall plays its landing (the low start, the spring up and its haptic): only when a sheet was
    /// handed over to it. A paywall opened any other way (a relaunch, outside the first run) rests in place, silent.
    static func lands(handedOver: Bool, reduceMotion: Bool) -> Bool {
        handedOver && !reduceMotion
    }
}

private struct FirstEpisodeHandOverKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Set by the first-run hosts: the namespace the tease's sheet and the paywall's mini player share.
    var firstEpisodeHandOver: Namespace.ID? {
        get { self[FirstEpisodeHandOverKey.self] }
        set { self[FirstEpisodeHandOverKey.self] = newValue }
    }
}

extension View {
    /// One end of the hand-over: the sheet (`isSource` while it shows) or the mini player.
    @ViewBuilder
    func firstEpisodeHandOver(_ namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedGeometryEffect(id: FirstEpisodeHandOver.id, in: namespace)
        } else {
            self
        }
    }
}
