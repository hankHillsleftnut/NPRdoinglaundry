//
//  JournalSendMotionTests.swift
//  B.chat-motion (change 5b · F129): A "lift and place" is the default; B "develop in place" only behind
//  the DEBUG switch; A starts the words at the box, never above their line.
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.serialized)
struct JournalSendMotionTests {
    @Test("A, lift and place, is the default; the DEBUG switch picks B, develop in place")
    func pick() {
        let defaults = UserDefaults.standard
        let kept = defaults.object(forKey: JournalSendMotion.debugKey)
        defer { defaults.set(kept, forKey: JournalSendMotion.debugKey) }
        defaults.removeObject(forKey: JournalSendMotion.debugKey)
        #expect(JournalSendMotion.current == .liftAndPlace)
        defaults.set(true, forKey: JournalSendMotion.debugKey)
        #expect(JournalSendMotion.current == .developInPlace)
        defaults.set(false, forKey: JournalSendMotion.debugKey)
        #expect(JournalSendMotion.current == .liftAndPlace)
    }

    @Test("A starts the words at the box: the composer's height below their line, never above it")
    func start() {
        #expect(JournalSendMotion.start(rise: 96) == 96)
        #expect(JournalSendMotion.start(rise: 0) == RDimension.space3)
        #expect(JournalSendMotion.start(rise: -40) == RDimension.space3)
    }
}
