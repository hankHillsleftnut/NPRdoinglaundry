//
//  FirstHomeFilmUITests.swift
//  S.shell-bugs films (post-alpha items 7, 9, 10): a real finger on first home after the sample onboarding, paced so
//  a recording can be read frame by frame. Skipped unless the runner is given FILM=1 (TEST_RUNNER_FILM=1).
//
import XCTest

final class FirstHomeFilmUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FILM"] == "1", "films only")
    }

    @MainActor
    private func launchFirstHome() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-Flow", "sample", "-FlowStart", "firstHome"]
        app.launch()
        XCTAssertTrue(app.buttons["all journals"].firstMatch.waitForExistence(timeout: 25))
        Thread.sleep(forTimeInterval: 1.5)
        return app
    }

    /// Item 7: the button opens the drawer, its foot opens settings; back, close, then the edge swipe opens it.
    @MainActor
    func testFilm7Drawer() {
        let app = launchFirstHome()
        app.buttons["all journals"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        let foot = app.descendants(matching: .any)["drawer.account"].firstMatch
        XCTAssertTrue(foot.waitForExistence(timeout: 5))
        foot.tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings.row.talkOrRead"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons["back"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        // close the drawer by swiping it back, then open it again from the edge
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        Thread.sleep(forTimeInterval: 1.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        XCTAssertTrue(foot.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
    }

    /// Items 9 and 10: the card raises the player over the tab bar; a drag lets it go in one move into the mini player.
    @MainActor
    func testFilm9and10PlayerSheet() {
        let app = launchFirstHome()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'first episode'")).firstMatch
        if card.waitForExistence(timeout: 5) {
            card.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.165)).tap()
        }
        Thread.sleep(forTimeInterval: 3)
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
        top.press(
            forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)),
            withVelocity: .default,
            thenHoldForDuration: 0
        )
        Thread.sleep(forTimeInterval: 3)
    }
}
