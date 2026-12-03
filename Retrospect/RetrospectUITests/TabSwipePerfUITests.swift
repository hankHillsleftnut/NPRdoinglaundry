//
//  TabSwipePerfUITests.swift
//  F568: the swipe between the four tab pages, measured. The shell on its samples (all four pages and the
//  mini-player), a real finger drag across every page and back, and XCTest's own animation metrics read against the
//  app's two signpost intervals ("tab swipe drag", "tab swipe settle"): hitch time ratio (ms per s), frame rate and
//  frame count. On a phone these are the real numbers; on a simulator only the counts mean anything.
//  Not in Platform.xctestplan; run it by name:
//    xcodebuild test -scheme "Retrospect · Perf" -only-testing:RetrospectUITests/TabSwipePerfUITests …
//
import XCTest

final class TabSwipePerfUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSwipeAcrossEveryPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-Screen", "shell", "-State", "everyPlayer", "-Data", "sample", "-ShellPerfProbe", "YES"]
        let subsystem = "com.shauryanarang.Retrospect"
        let drag = XCTOSSignpostMetric(subsystem: subsystem, category: "swipe", name: "tab swipe drag")
        let settle = XCTOSSignpostMetric(subsystem: subsystem, category: "swipe", name: "tab swipe settle")
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        measure(metrics: [drag, settle], options: options) {
            app.launch()
            XCTAssertTrue(app.buttons["tab.goals"].waitForExistence(timeout: 15), app.debugDescription)
            // every page is built before anything is timed (a page is built the first time it is shown)
            lap(app, slow: false)
            startMeasuring()
            lap(app, slow: true)
            lap(app, slow: false)
            stopMeasuring()
            app.terminate()
        }
    }

    /// From podcasts: on to goals and you, back through goals and podcasts to the journal, and on to podcasts again.
    @MainActor
    private func lap(_ app: XCUIApplication, slow: Bool) {
        let turns: [(left: Bool, lands: String)] = [
            (true, "tab.goals"), (true, "tab.you"), (false, "tab.goals"), (false, "tab.podcasts"), (false, "tab.journal"), (true, "tab.podcasts"),
        ]
        let window = app.windows.firstMatch
        for turn in turns {
            // on the page's title, clear of any card with a swipe of its own
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: turn.left ? 0.85 : 0.15, dy: 0.13))
            let to = window.coordinate(withNormalizedOffset: CGVector(dx: turn.left ? 0.15 : 0.85, dy: 0.13))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: slow ? .slow : .fast, thenHoldForDuration: 0)
            let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons[turn.lands])
            XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 5), .completed, "the swipe must land on \(turn.lands)")
        }
    }
}
