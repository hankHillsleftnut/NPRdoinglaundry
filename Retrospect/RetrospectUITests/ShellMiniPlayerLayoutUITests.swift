//
//  ShellMiniPlayerLayoutUITests.swift
//  The real SwiftUI delete button in ShellPage → JournalDrawerStack → EntryScreen, with a sample
//  episode loaded. The unit suite measures the whole row even under an injected overlap; this suite
//  sends actual taps and requires the delete dialog. Platform.xctestplan selects only this UI suite,
//  so the regular locked lane gates real activation along with the full unit suite.
//
import XCTest

final class ShellMiniPlayerLayoutUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testDeleteRowClearsMiniPlayerAndOpensConfirmationInLight() {
        checkDeleteRow(appearance: "light")
    }

    @MainActor
    func testDeleteRowClearsMiniPlayerAndOpensConfirmationInDark() {
        checkDeleteRow(appearance: "dark")
    }

    @MainActor
    private func checkDeleteRow(appearance: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-Screen", "shell", "-State", "journalEntryMini", "-Data", "sample", "-Appearance", appearance]
        app.launch()
        defer { app.terminate() }
        let row = app.buttons["entry.delete"]
        let mini = app.otherElements["shell.entryMiniPlayer"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the real entry's delete row must load")
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "the shell's mini-player must load")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(row.frame), "the whole row must be on screen")
        XCTAssertLessThanOrEqual(row.frame.maxY, mini.frame.minY, "the mini-player must clear the whole row")
        XCTAssertFalse(row.frame.intersects(mini.frame))
        XCTAssertTrue(row.isHittable, "the production SwiftUI button must take the tap")
        XCTAssertFalse(app.buttons["dialog.confirm"].exists)
        // Tap the lower edge as well as the centre: visible words alone do not prove the full row works.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(app.buttons["dialog.confirm"].waitForExistence(timeout: 5), "tapping the delete row must open its confirmation")
        app.buttons["dialog.cancel"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["dialog.confirm"].waitForExistence(timeout: 5), "the row's centre must also activate the original button")
    }
}
