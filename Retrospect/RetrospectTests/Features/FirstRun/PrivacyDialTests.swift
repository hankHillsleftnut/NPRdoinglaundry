@testable import Retrospect
import SwiftUI
import Testing

/// Change 47 (F151, F222, F229), redone for F325: about a second and a half after the privacy page is up the lock
/// turns into a safe's dial, the dial turns its combination (a click each notch) and turns back into the lock. It
/// plays once, by itself, with no tap; the page's words never change; at rest the icon is the original.
struct PrivacyDialTests {
    @Test("the dial's turns click through one notch per 10°")
    func notches() {
        #expect(PrivacyDial.turns == [140, -90, 50])
        #expect(PrivacyDial.notch == 10)
        #expect(PrivacyDial.notchCount == 28)
    }

    @Test("rings only while it plays: none at rest, three while open")
    func ringsOnlyWhilePlaying() {
        #expect(PrivacyDial.rings(open: false) == 0)
        #expect(PrivacyDial.rings(open: true) == 3)
    }

    @Test("F325: it plays by itself a second or two after the page is up, and only once")
    func autoplaysOnce() {
        #expect(PrivacyDial.autoplayDelay >= 1)
        #expect(PrivacyDial.autoplayDelay <= 2)
        #expect(PrivacyDial.autoplays(played: false))
        #expect(!PrivacyDial.autoplays(played: true))
    }

    @Test("F325: at rest the disc is the lock alone; playing, it is the dial alone; one turns out as the other turns in")
    func oneGlyphAtATime() {
        let rest = PrivacyDial.face(open: false, reduceMotion: false)
        let playing = PrivacyDial.face(open: true, reduceMotion: false)
        #expect(rest.lockOpacity == 1 && rest.dialOpacity == 0)
        #expect(rest.lockTurn == 0 && rest.lockBlur == 0, "the resting lock is exactly the original")
        #expect(playing.lockOpacity == 0 && playing.dialOpacity == 1)
        #expect(playing.dialTurn == 0 && playing.dialBlur == 0, "the dial is upright and sharp before it turns")
        // the same way round both times: the lock leaves clockwise, the dial arrives from anticlockwise
        #expect(playing.lockTurn > 0)
        #expect(rest.dialTurn < 0)
    }

    @Test("F325, Reduce Motion: a plain cross-fade, nothing turns or blurs")
    func reduceMotionCrossFades() {
        for open in [true, false] {
            let face = PrivacyDial.face(open: open, reduceMotion: true)
            #expect(face.lockTurn == 0 && face.dialTurn == 0)
            #expect(face.lockBlur == 0 && face.dialBlur == 0)
            #expect(face.lockOpacity + face.dialOpacity == 1)
        }
    }

    @Test("F325: the page's words are the model's, whatever the dial does")
    func wordsNeverChange() {
        #expect(PrivacyModel.body.hasPrefix("i only read what you connect"))
    }
}
