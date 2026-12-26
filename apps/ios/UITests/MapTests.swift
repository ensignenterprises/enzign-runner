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
        app.buttons["Activity"].tap()
        XCTAssertTrue(app.buttons["Records"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Month"].isSelected, "The home screen forgot its period")
        XCTAssertFalse(app.maps.firstMatch.exists, "The map stayed loaded")
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch(["-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        waitUntilRead(app)
        openMap(in: app)
        XCTAssertTrue(count("On the map: 3", in: app).waitForExistence(timeout: 30))
        // Nobody ran the same way twice yet.
        XCTAssertFalse(app.buttons["My routes"].exists)
        XCTAssertFalse(app.buttons["My hills"].exists)
        saveMap("55-map-large-text")
    }

    @MainActor func testNoRunsYet() {
        let app = launch([])
        // Health can take a while to start on a new simulator.
        XCTAssertTrue(app.buttons["Map"].waitForExistence(timeout: 120))
        app.buttons["Map"].tap()
        XCTAssertTrue(app.staticTexts["No routes"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.maps.firstMatch.exists)
        save("56-map-empty")
    }

    @MainActor private func openMap(in app: XCUIApplication) {
        let tab = app.buttons["Map"]
        tab.tap()
        XCTAssertTrue(tab.isSelected)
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
        for _ in 0..<10 where count("On the map: 79", in: app).exists { sleep(1) }
        XCTAssertFalse(count("On the map: 79", in: app).exists)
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
