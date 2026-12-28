import XCTest

/// Routes, hills, what stands out about a run, and races against earlier runs.
final class PlaceTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testRacesEarlierRuns() {
        let app = launch(["-many-sample-runs"])
        waitUntilRead(app)
        let newest = app.buttons.matching(NSPredicate(format: "identifier == 'run' AND value CONTAINS 'record: 5 km'"))
        XCTAssertTrue(newest.firstMatch.waitForExistence(timeout: 60), "The newest run holds no record")
        newest.firstMatch.tap()
        // A rank on its route and one on a hill, after its record. Comparing
        // months of runs takes a while on a busy Mac.
        let findings = app.buttons.matching(identifier: "finding")
        XCTAssertTrue(app.buttons["Record over 5 km"].waitForExistence(timeout: 30), "The run's page has no record")
        XCTAssertTrue(findings.element(boundBy: 1).waitForExistence(timeout: 120), "Ranks shown: \(findings.count)")
        saveMap("60-run-findings")
        app.buttons["Replay"].tap()
        race("61-race", in: app)
        let rivals = app.buttons["Past runs"]
        rivals.tap()
        waitUntil("Past runs is off") { !rivals.isSelected }
        waitUntil("No gaps are left") { !gaps(in: app).firstMatch.exists }
        save("62-race-alone")
        app.buttons["Close"].tap()
        XCTAssertTrue(findings.element(boundBy: 0).waitForExistence(timeout: 10))

        findings.element(boundBy: 0).tap()
        waitForRace(in: app)
        saveMap("63-route")
        let heart = app.buttons["Heart rate"]
        heart.tap()
        XCTAssertTrue(heart.isSelected)
        name("Park loop", in: app)
        let hide = app.buttons["Hide start and finish"]
        XCTAssertFalse(hide.isSelected)
        hide.tap()
        XCTAssertTrue(hide.isSelected)
        waitForRace(in: app)
        saveMap("64-route-hidden-ends")
        takeOutAndPutBack(in: app)

        // Back to the run, and then to the list of runs.
        for _ in 0..<2 {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
        }
        lookAtTheLists(in: app)
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch([
            "-many-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        waitUntilRead(app)
        app.buttons["recap"].tap()
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 30))
        save("78-recap-large-text")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["recap"].waitForExistence(timeout: 10))
        let map = app.buttons["Run map"]
        for _ in 0..<4 where !map.isHittable { app.swipeUp() }
        map.tap()
        let routes = app.buttons["My routes"]
        XCTAssertTrue(routes.waitForExistence(timeout: 30))
        routes.tap()
        let route = app.buttons.matching(identifier: "place").firstMatch
        XCTAssertTrue(route.waitForExistence(timeout: 10))
        save("70-map-routes-large-text")
        route.tap()
        waitForRace(in: app)
        save("71-route-large-text")
        app.swipeUp()
        save("72-route-large-text-below")
        app.buttons["Race"].tap()
        XCTAssertTrue(gaps(in: app).firstMatch.waitForExistence(timeout: 30))
        save("73-race-large-text")
        XCTAssertTrue(app.buttons["Play"].isHittable)
    }

    /// The button is there at once, but works only when the way was read.
    @MainActor private func waitForRace(in app: XCUIApplication) {
        let start = app.buttons["Race"]
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        for _ in 0..<30 where !start.isEnabled { sleep(1) }
        XCTAssertTrue(start.isEnabled)
    }

    /// Plays for a moment. The best run gets ahead of the others.
    @MainActor private func race(_ screenshot: String, in app: XCUIApplication) {
        let slowest = gaps(in: app).element(boundBy: 3)
        XCTAssertTrue(slowest.waitForExistence(timeout: 30))
        XCTAssertEqual(slowest.value as? String, "Even")
        app.buttons["Play"].tap()
        sleep(4)
        saveMap(screenshot)
        XCTAssertEqual((slowest.value as? String)?.hasSuffix("ahead"), true)
    }

    @MainActor private func gaps(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Against'"))
    }

    @MainActor private func name(_ name: String, in app: XCUIApplication) {
        app.buttons["Edit name"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5))
    }

    @MainActor private func takeOutAndPutBack(in app: XCUIApplication) {
        let fastest = app.buttons.matching(identifier: "attempt").firstMatch
        for _ in 0..<4 where !fastest.isHittable { app.swipeUp() }
        let before = fastest.label
        fastest.press(forDuration: 1.2)
        let takeOut = app.buttons["Take out"]
        XCTAssertTrue(takeOut.waitForExistence(timeout: 5))
        takeOut.tap()
        // The menu closes with an animation.
        sleep(1)
        XCTAssertNotEqual(fastest.label, before)

        let removed = app.buttons["Runs taken out"]
        for _ in 0..<6 where !(removed.exists && removed.isHittable) { app.swipeUp() }
        removed.tap()
        let run = app.buttons.matching(identifier: "removed").firstMatch
        // The list makes a row only once it is on the screen.
        for _ in 0..<2 where !(run.waitForExistence(timeout: 2) && run.isHittable) { app.swipeUp() }
        save("65-route-taken-out")
        run.tap()
        sleep(1)
        XCTAssertFalse(removed.exists)
    }

    @MainActor private func lookAtTheLists(in app: XCUIApplication) {
        app.buttons["Run map"].tap()
        let routes = app.buttons["My routes"], hills = app.buttons["My hills"]
        XCTAssertTrue(routes.waitForExistence(timeout: 30))
        routes.tap()
        XCTAssertTrue(routes.isSelected)
        XCTAssertTrue(app.buttons["Route, Park loop"].waitForExistence(timeout: 10))
        saveMap("66-map-routes")
        hills.tap()
        XCTAssertTrue(hills.isSelected)
        XCTAssertFalse(routes.isSelected)
        save("67-map-hills")
        app.buttons.matching(identifier: "place").firstMatch.tap()
        waitForRace(in: app)
        saveMap("68-hill")
        app.buttons["Race"].tap()
        race("69-hill-race", in: app)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Race"].waitForExistence(timeout: 10))
    }
}
