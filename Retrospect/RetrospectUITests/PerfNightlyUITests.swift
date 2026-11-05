import XCTest

/// A separate Debug scheme: never part of Platform.xctestplan.
final class PerfNightlyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func application(_ screen: String, _ state: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-Screen", screen, "-State", state, "-Data", "sample", "-Appearance", "light"]
        return app
    }

    private func options(manual: Bool = false) -> XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        if manual {
            options.invocationOptions = [.manuallyStart, .manuallyStop]
        }
        return options
    }

    @MainActor
    func testLaunch() throws {
        let app = application("journal", "full")
        let samples = PerfSamples()
        measure(metrics: [PerfMetric(XCTApplicationLaunchMetric(), samples)], options: options()) {
            app.launch()
        }
        app.terminate()
        try attach(samples, test: "launch")
    }

    @MainActor
    func testJournalScroll() throws {
        try scroll("journal", test: "journalScroll", firstRow: "dentist at 3 today, dreading it")
    }

    @MainActor
    func testDrawerScroll() throws {
        try scroll("JR-3", test: "drawerScroll", firstRow: "dentist at 3 today, dreading it")
    }

    @MainActor
    func testLibraryScroll() throws {
        try scroll("PC-1", test: "libraryScroll", firstRow: "the week you stopped rushing")
    }

    @MainActor
    private func scroll(_ screen: String, test: String, firstRow: String) throws {
        let app = application(screen, "many")
        let samples = PerfSamples()
        defer { app.terminate() }
        measure(
            metrics: [PerfMetric(XCTOSSignpostMetric.scrollingAndDecelerationMetric, samples), PerfMetric(XCTClockMetric(), samples)],
            options: options(manual: true)
        ) {
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", firstRow)).firstMatch.waitForExistence(timeout: 10))
            let scroll = app.scrollViews.firstMatch
            XCTAssertTrue(scroll.waitForExistence(timeout: 10))
            XCTAssertGreaterThanOrEqual(scroll.frame.height, app.windows.firstMatch.frame.height * 0.6, app.debugDescription)
            startMeasuring()
            for _ in 0 ..< 3 {
                scroll.swipeUp(velocity: .fast)
            }
            for _ in 0 ..< 3 {
                scroll.swipeDown(velocity: .fast)
            }
            stopMeasuring()
            app.terminate()
        }
        try attach(samples, test: test)
    }

    @MainActor
    func testTapToPlaying() throws {
        let app = application("player", "tease-still")
        let samples = PerfSamples()
        defer { app.terminate() }
        measure(metrics: [PerfMetric(XCTClockMetric(), samples)], options: options(manual: true)) {
            app.launch()
            let transport = app.buttons["transport.well"]
            XCTAssertTrue(transport.waitForExistence(timeout: 10))
            // tease-still opens playing: pause before timing the next play.
            transport.tap()
            XCTAssertTrue(NSPredicate(format: "label == 'play'").evaluate(with: transport))
            startMeasuring()
            transport.tap()
            // Buffering also says "pause"; the DEBUG value distinguishes the next clock beat.
            let playing = NSPredicate(format: "label == 'pause' AND value == 'playing'")
            expectation(for: playing, evaluatedWith: transport)
            waitForExpectations(timeout: 10)
            stopMeasuring()
            app.terminate()
        }
        try attach(samples, test: "tapToPlaying")
    }

    private func attach(_ samples: PerfSamples, test: String) throws {
        let data = try JSONSerialization.data(withJSONObject: ["test": test, "measurements": samples.medians()], options: [.sortedKeys])
        let attachment = XCTAttachment(data: data + Data([10]), uniformTypeIdentifier: "public.json")
        attachment.name = "perf.json"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Wrap the public metric protocol so the attachment contains the same measurements XCTest reports.
private final class PerfMetric: NSObject, XCTMetric {
    private let metric: any XCTMetric
    private let samples: PerfSamples

    init(_ metric: any XCTMetric, _ samples: PerfSamples) {
        self.metric = metric
        self.samples = samples
    }

    func copy(with zone: NSZone? = nil) -> Any {
        PerfMetric(metric.copy(with: zone) as! any XCTMetric, samples)
    }

    func willBeginMeasuring() { metric.willBeginMeasuring?() }
    func didStopMeasuring() { metric.didStopMeasuring?() }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        let measurements = try metric.reportMeasurements(from: startTime, to: endTime)
        samples.record(measurements)
        return measurements
    }
}

private final class PerfSamples {
    private var values: [String: [Double]] = [:]
    private var descriptions: [String: (String, String)] = [:]
    private let lock = NSLock()

    func record(_ measurements: [XCTPerformanceMeasurement]) {
        lock.lock()
        defer { lock.unlock() }
        for measurement in measurements {
            values[measurement.identifier, default: []].append(measurement.doubleValue)
            descriptions[measurement.identifier] = (measurement.displayName, measurement.unitSymbol)
        }
    }

    func medians() -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return values.keys.sorted().compactMap { key in
            // XCTest discards a warm-up iteration. Some metrics report it to their delegate too.
            let sorted = Array(values[key, default: []].suffix(5)).sorted()
            guard !sorted.isEmpty, let description = descriptions[key] else { return nil }
            let middle = sorted.count / 2
            let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
            return ["identifier": key, "displayName": description.0, "unit": description.1, "measurements": [median]]
        }
    }
}
