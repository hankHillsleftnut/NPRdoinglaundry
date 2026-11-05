import Foundation
import Testing

/// CI.small: the account page is a full-screen cover, so the shell's "a sheet host is already above" flag
/// must be reset inside it. Dropping that line makes sheets opened from the account page vanish.
struct AccountCoverFenceTests {
    @Test("source fence: the account cover resets rSheetHostAbove to false")
    func accountCoverResetsSheetHost() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Features/Journal/LiveJournalRoot.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        let cover = try #require(text.components(separatedBy: ".fullScreenCover(isPresented: $account.isShown)").dropFirst().first)
        let body = String(cover.prefix(600))
        #expect(body.contains(".environment(\\.rSheetHostAbove, false)"), "the account cover no longer resets rSheetHostAbove")
    }
}
