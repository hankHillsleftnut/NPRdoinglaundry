//
//  JournalViewModel+Brief.swift
//  JR.live.brief: the brief card's sheet. The card's body (or a play with no sound to play) raises JR-2 over
//  today's brief and the one player; the old text sheet is gone. Split out of `JournalViewModel` only for size.
//
import Foundation

extension JournalViewModel {
    /// The card's body: JR-2 over today's brief. The brief is loaded into the player if the player isn't on it
    /// yet, never started: the sheet's transport does that.
    func open() async {
        await showBrief()
    }

    /// The brief's sheet: the host's (JR-2 in the demo's shell, `openBrief`, which keeps winning), else JR-2 over
    /// the one player. No player (the sample page without one), no sheet: never a dead control. With no audio
    /// nothing is loaded and the sheet opens on the words.
    func showBrief() async {
        if let openBrief {
            openBrief()
            return
        }
        guard let brief, let playback else { return }
        await readShapeRecord()
        if playback.item?.id != brief.id, let audio = brief.audio {
            await playback.load(Self.item(for: brief, audio: audio))
            if player?.state == .paused {
                resumeShapePosition(playback, duration: audio.durationSeconds, replay: record?.doneAt != nil)
            }
        }
        presentBrief()
    }

    /// Raises JR-2 over the brief and the player as they are now (nothing is loaded here).
    func presentBrief() {
        if let openBrief {
            openBrief()
            return
        }
        guard let brief, let playback else { return }
        briefSheet = BriefSheetModel(
            playback: playback,
            content: BriefSheetContent(brief: brief),
            itemID: brief.id,
            headline: "today's brief",
            hasAudio: brief.audio != nil,
            onCollapse: { [weak self] in self?.closeBrief() }
        )
        playerShown = true
    }

    /// Closes the sheet: the collapse, and a swipe down (the page calls this when `playerShown` goes false).
    func closeBrief() {
        playerShown = false
        briefSheet = nil
    }
}
