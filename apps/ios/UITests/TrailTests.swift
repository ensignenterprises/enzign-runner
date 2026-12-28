import XCTest

/// Finds a real trail near a fixed place, saves its map and hikes along it.
/// Everything comes from files in the app, so it works without the web.
final class TrailTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testFindsSavesAndHikesATrail() {
        let app = launch(["-sample-runs", "-sample-trails"])
        openTrails(in: app)
        let download = app.buttons["Download New Hampshire"]
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        save("80-trail-regions")
        download.tap()

        // The closest one is first.
        let rows = app.buttons.matching(identifier: "trail")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30))
        waitUntil("The closest trail isn't first") { rows.element(boundBy: 0).label == "Lost Pond Trail" }
        saveMap("81-trails-near-me")
        search(in: app)
        filter(in: app)

        rows.element(boundBy: 0).tap()
        let saveOffline = app.buttons["Save offline"]
        XCTAssertTrue(saveOffline.waitForExistence(timeout: 10))
        saveMap("85-trail")
        saveOffline.tap()
        let saved = app.buttons["Saved offline"]
        XCTAssertTrue(saved.waitForExistence(timeout: 60), "The offline map wasn't saved")
        saveMap("86-trail-saved")
        app.buttons["Open map"].tap()
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 10))
        saveMap("87-offline-map")
        app.buttons["Follow"].tap()
        XCTAssertTrue(app.buttons["Follow"].isSelected)
        saveMap("88-offline-map-here")
        app.buttons["Close"].tap()

        hike(in: app)
    }

    @MainActor func testRemovesATrailAndARegion() {
        let app = launch(["-sample-runs", "-sample-trails"])
        openTrails(in: app)
        app.buttons["Download New Hampshire"].tap()
        let row = app.buttons.matching(identifier: "trail").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        waitUntil("The closest trail isn't first") { row.label == "Lost Pond Trail" }
        row.tap()
        app.buttons["Save offline"].tap()
        let saved = app.buttons["Saved offline"]
        XCTAssertTrue(saved.waitForExistence(timeout: 60))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Saved trails stay without their region.
        app.buttons["Regions"].tap()
        let remove = app.buttons["Remove New Hampshire"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        save("92-trail-regions-saved")
        remove.tap()
        XCTAssertTrue(app.buttons["Download New Hampshire"].waitForExistence(timeout: 10))
        closeSheet(in: app)
        let shelf = app.buttons["Saved offline"]
        XCTAssertTrue(shelf.waitForExistence(timeout: 10))
        if !shelf.isSelected { shelf.tap() }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        saved.tap()
        let confirm = app.buttons["Remove map"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Not there anymore"].waitForExistence(timeout: 10))
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch([
            "-sample-runs", "-sample-trails", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
        ])
        openTrails(in: app)
        app.buttons["Download New Hampshire"].tap()
        let row = app.buttons.matching(identifier: "trail").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        saveMap("93-trails-large-text")
        app.buttons["Filter"].tap()
        XCTAssertTrue(app.buttons["Hard"].waitForExistence(timeout: 5))
        save("94-trail-filter-large-text")
        closeSheet(in: app)
        row.tap()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 10))
        saveMap("95-trail-large-text")
    }

    /// Taps beside it. A swipe could also scroll what is in it.
    @MainActor private func closeSheet(in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        // Until then it takes every tap.
        sleep(1)
    }

    @MainActor private func openTrails(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Map"].waitForExistence(timeout: 120))
        app.buttons["Map"].tap()
        let trails = app.buttons["Trails"]
        XCTAssertTrue(trails.waitForExistence(timeout: 30))
        trails.tap()
        waitUntil("The trails didn't open") { trails.isSelected }
    }

    @MainActor private func search(in app: XCUIApplication) {
        let rows = app.buttons.matching(identifier: "trail")
        app.buttons["Search"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("tuckerman rav")
        waitUntil("The name wasn't found") { rows.element(boundBy: 0).label.hasPrefix("Tuckerman Ravine") }
        saveMap("82-trail-search")
        app.buttons["End search"].tap()
        waitUntil("The search didn't end") { rows.element(boundBy: 0).label == "Lost Pond Trail" }
    }

    @MainActor private func filter(in app: XCUIApplication) {
        let rows = app.buttons.matching(identifier: "trail"), filter = app.buttons["Filter"]
        filter.tap()
        let hard = app.buttons["Hard"]
        XCTAssertTrue(hard.waitForExistence(timeout: 5))
        hard.tap()
        XCTAssertTrue(hard.isSelected)
        save("83-trail-filter")
        closeSheet(in: app)
        waitUntil("The filter did nothing") { rows.element(boundBy: 0).exists && rows.element(boundBy: 0).label != "Lost Pond Trail" }
        saveMap("84-trails-hard")
        filter.tap()
        XCTAssertTrue(hard.waitForExistence(timeout: 5))
        hard.tap()
        closeSheet(in: app)
        waitUntil("The filter stayed on") { rows.element(boundBy: 0).exists && rows.element(boundBy: 0).label == "Lost Pond Trail" }
    }

    @MainActor private func hike(in app: XCUIApplication) {
        app.buttons["Start"].firstMatch.tap()
        let hike = app.buttons["Hike"]
        XCTAssertTrue(hike.waitForExistence(timeout: 10))
        XCTAssertTrue(hike.isSelected, "A trail starts a hike")
        saveMap("89-trail-ready")
        app.buttons["Start"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 20))
        sleep(5)
        saveMap("90-trail-live")
        app.buttons["Pause"].tap()
        let finish = app.buttons["Finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30))
        save("91-trail-hiked")
    }
}
