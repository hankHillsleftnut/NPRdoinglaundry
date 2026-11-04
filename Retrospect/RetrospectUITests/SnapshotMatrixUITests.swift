//
//  SnapshotMatrixUITests.swift
//  P.snapshots.a: shoots the matrix `scripts/snapshots/matrix.mjs` wrote. Reads `SNAPSHOT_MATRIX` (the JSON
//  file) and `SNAPSHOT_OUT` (the folder) from its environment: `scripts/snapshots/run.sh` passes them as
//  `TEST_RUNNER_SNAPSHOT_MATRIX` / `TEST_RUNNER_SNAPSHOT_OUT` to test-without-building, which works because the
//  `Retrospect · Snapshots` scheme has no test plan (`TEST_RUNNER_*` do not cross a test plan). Launches each
//  case in the launcher (`-Screen <id> -State <name> -Data sample -Appearance light|dark`), waits until the screen
//  is idle (two consecutive 250 ms frames with the same bytes, at most 6 s; canonical loading cases bypass
//  that wait), saves `<out>/<screen>__<state>__<light|dark>.png`, and writes the `slot.*` element frames (P.snapshots.b
//  reads them) to `<out>/frames.json`. One size only: iPhone 17 Pro (402 pt), the simulator `scripts/snapshots/run.sh`
//  picks. Skipped when `SNAPSHOT_MATRIX` is not set, so a plain UI test run never shoots anything. The UI target
//  is NOT in Platform.xctestplan (as ShareSheetLayoutUITests states); the `Retrospect · Snapshots` scheme runs it.
//
import XCTest

final class SnapshotMatrixUITests: XCTestCase {
    struct Case: Decodable {
        let screen: String
        let state: String
        let appearance: String

        var name: String {
            "\(screen)__\(state)__\(appearance)"
        }
    }

    struct Matrix: Decodable {
        let cases: [Case]
        let loadingCases: [String]
    }

    private struct Frame: Encodable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testRSlotAttachesIdentifierInDebug() {
        let app = XCUIApplication()
        app.launchArguments = ["-Screen", "JR-1", "-State", "full", "-Data", "sample", "-Appearance", "light"]
        app.launch()
        defer { app.terminate() }
        let slot = app.descendants(matching: .any).matching(identifier: "slot.journal.thread").firstMatch
        XCTAssertTrue(slot.waitForExistence(timeout: 6), "rSlot must attach its identifier to the DEBUG container")
    }

    @MainActor
    func testShootTheMatrix() throws {
        let env = ProcessInfo.processInfo.environment
        guard let matrixPath = env["SNAPSHOT_MATRIX"], !matrixPath.isEmpty else {
            throw XCTSkip("SNAPSHOT_MATRIX not set: nothing to shoot (scripts/snapshots/run.sh sets it)")
        }
        let out = URL(fileURLWithPath: env["SNAPSHOT_OUT"] ?? NSTemporaryDirectory(), isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let matrix = try JSONDecoder().decode(Matrix.self, from: Data(contentsOf: URL(fileURLWithPath: matrixPath)))
        var frames: [String: [String: Frame]] = [:]
        for item in matrix.cases {
            let app = XCUIApplication()
            app.launchArguments = ["-Screen", item.screen, "-State", item.state, "-Data", "sample", "-Appearance", item.appearance]
            app.launch()
            if app.otherElements["screen.unknown"].waitForExistence(timeout: 1) {
                XCTFail("\(item.name): the launcher did not know this screen or state")
                app.terminate()
                continue
            }
            let shot: Data
            if matrix.loadingCases.contains(item.name) {
                // The launcher's check above allows the delayed skeleton to appear. Do not wait out shimmer.
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                shot = XCUIScreen.main.screenshot().pngRepresentation
            } else {
                shot = waitUntilIdle()
            }
            do {
                try shot.write(to: out.appendingPathComponent("\(item.name).png"))
            } catch {
                XCTFail("\(item.name): could not save the still: \(error)")
            }
            frames[item.name] = slotFrames(app)
            app.terminate()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(frames).write(to: out.appendingPathComponent("frames.json"))
    }

    /// The first still that equals the one 250 ms before it, or the last one after 6 s (the shimmer never settles).
    @MainActor
    private func waitUntilIdle() -> Data {
        var previous = XCUIScreen.main.screenshot().pngRepresentation
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let next = XCUIScreen.main.screenshot().pngRepresentation
            if next == previous {
                return next
            }
            previous = next
        }
        return previous
    }

    /// Every element whose identifier starts with `slot.` (P.snapshots.b's `rSlot`), by identifier, in points.
    @MainActor
    private func slotFrames(_ app: XCUIApplication) -> [String: Frame] {
        var out: [String: Frame] = [:]
        let slots = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slot.'"))
        for element in slots.allElementsBoundByIndex {
            let f = element.frame
            out[element.identifier] = Frame(x: f.minX, y: f.minY, width: f.width, height: f.height)
        }
        return out
    }
}
