//
//  DemoPicks.swift
//  N49 (founder, 7 Dec: "All of the interactions right now are good for so far ... turn it into a PR and ship it"):
//  in the Retro Demo build (RETRO_DEMO) the picks are the defaults, so the app opened from the home screen, with no
//  launch arguments, is the demo he graded. A flag given at launch still wins, so every other version stays one
//  argument away. The main app (no RETRO_DEMO) reads its launch arguments exactly as before.
//
import Foundation

#if DEBUG

enum DemoPicks {
    /// The picks, as their launch flags and values.
    static let picks: [String: String] = [
        "-DemoContainer": "A", // 76 A: the written piece carries its cards
        "-DemoTab": "podcasts", // opens on sessions
        "-DemoPlus": "A", // the waveform button
        "-DemoBorn": "button", // N36: a new journal grows out of the button
        "-DemoReadyMark": "A", // N39: the hairline once he has started a session
        "-DemoJournalWrite": "A", // Retro writes only the first turn onto the page
        "-DemoInput": "B", // one field
        "-DemoTalkButton": "A", // N43/N45/N46: no send, the mic shows on and off, the flat stop
        "-DemoHeat": "row", // N46: the heat map in the pill
        "-DemoOpen": "genie", // N47: the genie open and close
        "-DemoReadyEyebrow": "A", // N48: "new · ready" clear of the corner
    ]

    /// The launch arguments, with every pick the launch didn't name added (Retro Demo only).
    static let arguments: [String] = {
        var args = ProcessInfo.processInfo.arguments
        #if RETRO_DEMO
        for (flag, value) in picks.sorted(by: { $0.key < $1.key }) where !args.contains(flag) {
            args += [flag, value]
        }
        #endif
        return args
    }()

    /// A switch read from the defaults (`-DemoOpen genie` lands there too), falling back to the pick (Retro Demo only).
    static func string(_ key: String) -> String? {
        if let asked = UserDefaults.standard.string(forKey: key) { return asked }
        #if RETRO_DEMO
        return picks["-" + key]
        #else
        return nil
        #endif
    }
}
#endif
