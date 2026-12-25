import XCTest

/// Walks through the app with made-up runs and saves a picture of each screen.
final class FlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testLooksAtARunAndSharesIt() {
        let app = launch(["-sample-runs"])
        let rows = app.buttons.matching(identifier: "run")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 30))
        save("1-activity")

        rows.element(boundBy: 0).tap()
        let share = app.buttons["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 30))
        saveMap("2-run")
        let pace = app.buttons["Pace"], heartRate = app.buttons["Heart rate"]
        XCTAssertTrue(pace.isSelected)
        heartRate.tap()
        XCTAssertTrue(heartRate.isSelected)
        XCTAssertFalse(pace.isSelected)
        save("2a-run-heart-rate")
        let hidesEnds = app.buttons["Hide start and finish"]
        hidesEnds.tap()
        XCTAssertTrue(hidesEnds.isSelected)
        save("2b-run-hidden-ends")
        hidesEnds.tap()
        XCTAssertFalse(hidesEnds.isSelected)
        replay(in: app)

        let hill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Uphill'")).firstMatch
        XCTAssertTrue(hill.waitForExistence(timeout: 5))
        for _ in 0..<4 where !hill.isHittable { app.swipeUp() }
        hill.tap()
        XCTAssertTrue(hill.isSelected)
        save("3-hill")
        for _ in 0..<4 where !app.buttons["Replay"].isHittable { app.swipeDown() }
        saveMap("3a-hill-on-map")
        let miles = app.buttons.matching(NSPredicate(format: "label IN {'Miles', 'Kilometers'}")).firstMatch
        for _ in 0..<4 where !miles.isHittable { app.swipeUp() }
        miles.tap()
        save("4-miles")

        share.tap()
        let weather = app.buttons["Weather"]
        XCTAssertTrue(weather.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Route"].exists)
        save("5-share")
        weather.tap()
        XCTAssertFalse(weather.isSelected)
        save("6-share-without-weather")
        app.buttons["Send"].tap()
        sleep(2)
        save("7-send")
    }

    @MainActor func testShowsAHike() {
        let app = launch(["-sample-runs"])
        let hike = app.buttons.matching(identifier: "run").element(boundBy: 1)
        XCTAssertTrue(hike.waitForExistence(timeout: 30))
        hike.tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30))
        saveMap("8-hike")
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch(["-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        let run = app.buttons.matching(identifier: "run").element(boundBy: 0)
        XCTAssertTrue(run.waitForExistence(timeout: 30))
        run.tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30))
        saveMap("9-large-text")
        app.swipeUp()
        save("10-large-text-table")
    }

    @MainActor func testFirstLaunchOffersHealth() {
        let app = launch([])
        // Health can take a while to start on a new simulator.
        let isOffered = app.buttons["Connect Health"].waitForExistence(timeout: 120)
        save("0-first-launch")
        XCTAssertTrue(isOffered, app.debugDescription)
    }

    @MainActor private func replay(in app: XCUIApplication) {
        app.buttons["Replay"].tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        let position = app.descendants(matching: .any)["Position"].firstMatch
        XCTAssertTrue(position.exists)
        let start = position.value as? String
        XCTAssertEqual(start?.hasPrefix("0 seconds"), true)
        saveMap("2c-replay")

        app.buttons["Play"].tap()
        sleep(3)
        save("2d-replay-playing")
        XCTAssertNotEqual(position.value as? String, start)

        // At four times the speed it soon ends. After that only the drag moves it.
        let speed = app.buttons["Speed"]
        speed.tap()
        speed.tap()
        XCTAssertEqual(speed.value as? String, "4 times")
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 60))
        let end = position.value as? String

        position.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: position.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
        XCTAssertNotEqual(position.value as? String, end)
        saveMap("2e-replay-scrubbed")

        let follow = app.buttons["Follow"]
        follow.tap()
        XCTAssertFalse(follow.isSelected)
        saveMap("2f-replay-whole-route")
        close.tap()
        // Let the page come back.
        sleep(1)
    }

    /// Gives Apple's map images time to load. They can differ between runs, so
    /// nothing checks them.
    @MainActor private func saveMap(_ name: String) {
        sleep(4)
        save(name)
    }

    @MainActor private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    /// Saves to the folder CI uploads, when there is one.
    @MainActor private func save(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOTS"] else { return }
        // Let animations finish.
        sleep(1)
        let file = URL(filePath: folder).appending(path: "\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
    }
}
