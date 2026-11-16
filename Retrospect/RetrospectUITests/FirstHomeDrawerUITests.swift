//
//  FirstHomeDrawerUITests.swift
//  Post-alpha item 7 (F276, build 2c9598c8): after the sample onboarding the drawer button and the edge swipe did
//  nothing, so settings could not be reached. This walks it with a real finger: first home on the sample flow, the
//  button opens the drawer and its foot reaches settings; then the edge swipe opens it too.
//
import XCTest

final class FirstHomeDrawerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchFirstHome() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-Flow", "sample", "-FlowStart", "firstHome"]
        app.launch()
        let found = app.buttons["all journals"].firstMatch.waitForExistence(timeout: 25)
        if !found {
            print("TREE-DUMP\n" + app.debugDescription)
        }
        XCTAssertTrue(found, "first home shows its drawer button")
        return app
    }

    @MainActor
    func testDrawerButtonOpensTheDrawerAfterFirstRun() {
        let app = launchFirstHome()
        let button = app.buttons["all journals"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        let settings = app.descendants(matching: .any)["drawer.account"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "the drawer opened, its foot showing settings")
        settings.tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings.row.talkOrRead"].firstMatch.waitForExistence(timeout: 5), "settings is reachable")
    }

    @MainActor
    func testEdgeSwipeOpensTheDrawerAfterFirstRun() {
        let app = launchFirstHome()
        XCTAssertTrue(app.buttons["all journals"].firstMatch.waitForExistence(timeout: 10))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.descendants(matching: .any)["drawer.account"].firstMatch.waitForExistence(timeout: 5), "the edge swipe opened the drawer")
    }
}
