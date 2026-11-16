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
        // ShellPage's identifier is inherited by the full tray container. Its original episode button
        // distinguishes it from the page and tab bar without relying on the container's AX element type.
        let miniContainers = app.descendants(matching: .any).matching(identifier: "shell")
            .containing(.button, identifier: "the week you stopped rushing")
        let mini = miniContainers.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the real entry's delete row must load\n\(app.debugDescription)")
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "the shell's full mini-player must load\n\(app.debugDescription)")
        XCTAssertEqual(miniContainers.count, 1, "the episode must identify one full tray container\n\(app.debugDescription)")
        XCTAssertGreaterThanOrEqual(mini.frame.height, 64, "measure the full tray, not just its 44-point info button")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(row.frame), "the whole row must be on screen")
        XCTAssertLessThanOrEqual(row.frame.maxY, mini.frame.minY, "the mini-player must clear the whole row")
        XCTAssertFalse(row.frame.intersects(mini.frame))
        let originalRowFrame = row.frame
        XCTAssertTrue(row.isHittable, "the production SwiftUI button must take the tap")
        XCTAssertFalse(app.buttons["dialog.confirm"].exists)
        // Tap the lower edge as well as the centre: visible words alone do not prove the full row works.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(app.buttons["dialog.confirm"].waitForExistence(timeout: 5), "tapping the delete row must open its confirmation")
        app.buttons["dialog.cancel"].tap()
        // The row exists underneath the modal throughout dismissal; existence alone does not
        // mean its original button can receive the next tap after the scrim's exit transition.
        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.buttons["dialog.confirm"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed, "cancel must dismiss the confirmation")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, "the row must receive touches again after cancel")
        // Hittable alone can succeed with corrupt AX geometry: after modal dismissal the button
        // once inherited the full screen's frame, so its reported centre missed the visible row.
        XCTAssertEqual(row.frame, originalRowFrame, "cancel must restore the original full button frame\n\(app.debugDescription)")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(row.frame), "the reopened row stays on screen")
        XCTAssertLessThanOrEqual(row.frame.maxY, mini.frame.minY, "the reopened row must still clear the full mini-player")
        XCTAssertFalse(row.frame.intersects(mini.frame))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["dialog.confirm"].waitForExistence(timeout: 5), "the row's centre must also activate the original button")
    }
}
