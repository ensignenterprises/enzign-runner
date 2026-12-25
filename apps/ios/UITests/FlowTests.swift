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
        save("2-run")

        app.swipeUp()
        let hill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Uphill'")).firstMatch
        XCTAssertTrue(hill.waitForExistence(timeout: 5))
        hill.tap()
        XCTAssertTrue(hill.isSelected)
        save("3-hill")
        app.buttons.matching(NSPredicate(format: "label IN {'Miles', 'Kilometers'}")).firstMatch.tap()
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
        save("8-hike")
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch(["-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        let run = app.buttons.matching(identifier: "run").element(boundBy: 0)
        XCTAssertTrue(run.waitForExistence(timeout: 30))
        run.tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30))
        save("9-large-text")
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
