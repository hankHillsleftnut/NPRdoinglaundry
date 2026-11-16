//
//  ShellSwipeTapUITests.swift
//  F311: a touch that starts on a button and becomes the tab swipe never fires the button on its lift.
//  The shell on its samples, opened on podcasts: a real finger drag from the hero tile to the next page,
//  and the page turns with no sheet up. Not in Platform.xctestplan; run it by name.
//
import XCTest

final class ShellSwipeTapUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSwipeFromAButtonNeverFiresIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-Screen", "shell", "-State", "everyPlayer", "-Data", "sample"]
        app.launch()
        defer { app.terminate() }
        let hero = app.descendants(matching: .any).matching(identifier: "podcasts.hero").firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 15), app.debugDescription)
        let start = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let end = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons["tab.goals"])
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 5), .completed, "the swipe must turn the page to goals")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "player.transcript").firstMatch.exists, "no player sheet")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "brief.reading").firstMatch.exists, "no brief sheet")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }
}
