import XCTest

/// The map of every made-up run.
final class MapTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testMonthsOfRuns() {
        let app = launch(["-many-sample-runs"])
        waitUntilRead(app)
        app.buttons["Month"].tap()
        let bars = app.descendants(matching: .any)["Distance over time"].firstMatch
        XCTAssertTrue(bars.exists)
        openMap(in: app)
        waitUntil("VoiceOver can't reach the home screen") { !bars.exists }
        // It opens with only the runs.
        XCTAssertTrue(count("On the map: 78", in: app).waitForExistence(timeout: 30))
        app.buttons["Hikes"].tap()
        XCTAssertTrue(count("On the map: 79", in: app).waitForExistence(timeout: 30))
        saveMap("50-map")

        tapAStreet(in: app)
        XCTAssertFalse(count("On the map: 79", in: app).exists)
        saveMap("51-map-street")
        app.buttons.matching(identifier: "run").element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let showAll = app.buttons["Show all"]
        XCTAssertTrue(showAll.waitForExistence(timeout: 10))
        showAll.tap()
        XCTAssertTrue(count("On the map: 79", in: app).waitForExistence(timeout: 5))

        filter(in: app)
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Records"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Month"].isSelected, "The home screen forgot its period")
        XCTAssertFalse(app.maps.firstMatch.exists, "The map stayed loaded")
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch(["-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        waitUntilRead(app)
        openMap(in: app)
        XCTAssertTrue(count("On the map: 2", in: app).waitForExistence(timeout: 30))
        // Nobody ran the same way twice yet.
        XCTAssertFalse(app.buttons["My routes"].exists)
        XCTAssertFalse(app.buttons["My hills"].exists)
        saveMap("55-map-large-text")
    }

    @MainActor private func openMap(in app: XCUIApplication) {
        let map = app.buttons["Run map"]
        for _ in 0..<4 where !map.isHittable { app.swipeUp() }
        map.tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 30))
    }

    /// Goes across the middle of the map, where it has to cross a loop.
    @MainActor private func tapAStreet(in app: XCUIApplication) {
        let map = app.maps.firstMatch, showAll = app.buttons["Show all"]
        for step in 0..<11 where !showAll.exists {
            map.coordinate(withNormalizedOffset: CGVector(dx: 0.1 + 0.08 * Double(step), dy: 0.5)).tap()
            // Two quick taps would zoom in.
            _ = showAll.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(showAll.exists)
    }

    @MainActor private func filter(in app: XCUIApplication) {
        let runs = app.buttons["Runs"], hikes = app.buttons["Hikes"], ends = app.buttons["Hide starts and finishes"]
        runs.tap()
        XCTAssertTrue(count("On the map: 1", in: app).waitForExistence(timeout: 10))
        saveMap("52-map-hikes")
        hikes.tap()
        XCTAssertTrue(app.staticTexts["No routes"].waitForExistence(timeout: 10))
        runs.tap()
        XCTAssertTrue(count("On the map: 78", in: app).waitForExistence(timeout: 10))
        hikes.tap()

        // The oldest runs are from the year before the others.
        app.buttons["Year"].tap()
        let year = Calendar.current.component(.year, from: Date.now - 385 * 86_400)
        let choice = app.buttons["\(year)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        // How many depends on today's date.
        let fewer = NSPredicate(format: "label BEGINSWITH 'On the map: ' AND NOT label IN {'On the map: 0', 'On the map: 79'}")
        XCTAssertTrue(app.descendants(matching: .any).matching(fewer).firstMatch.waitForExistence(timeout: 10), "The year changed nothing")
        XCTAssertEqual(app.buttons["Year"].value as? String, "\(year)")
        saveMap("53-map-year")
        app.buttons["Year"].tap()
        app.buttons["All years"].tap()
        XCTAssertTrue(count("On the map: 79", in: app).waitForExistence(timeout: 10))

        ends.tap()
        XCTAssertTrue(ends.isSelected)
        // One run is too short to show any of it.
        XCTAssertTrue(count("On the map: 78", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 10))
        saveMap("54-map-hidden-ends")
        // A run opened from here doesn't show them either.
        app.buttons.matching(identifier: "run").element(boundBy: 0).tap()
        let runEnds = app.buttons["Hide start and finish"]
        XCTAssertTrue(runEnds.waitForExistence(timeout: 30))
        XCTAssertTrue(runEnds.isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(ends.waitForExistence(timeout: 10))
    }

    @MainActor private func count(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[label].firstMatch
    }
}
