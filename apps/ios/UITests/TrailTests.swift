import XCTest

/// The page about hiking: finds a real trail near a fixed place, likes it, saves
/// its map and hikes along it. Everything comes from files in the app, so it
/// works without the web.
final class TrailTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testFindsSavesAndHikesATrail() {
        let app = launch(["-sample-runs", "-sample-trails"])
        openHiking(in: app)
        let download = app.buttons["Download New Hampshire"]
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        save("80-hiking-regions")
        download.tap()

        // The closest one is first.
        let rows = rows(in: app)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30))
        waitUntil("The closest trail isn't first") { rows.element(boundBy: 0).label == "Lost Pond Trail" }
        search(in: app)
        filter(in: app)

        rows.element(boundBy: 0).tap()
        let get = app.buttons["Download map"]
        XCTAssertTrue(get.waitForExistence(timeout: 10))
        XCTAssertEqual((get.value as? String)?.hasPrefix("~"), true)
        saveMap("85-trail")
        lookAtTheWeather(in: app)
        get.tap()
        XCTAssertTrue(app.buttons["Offline map"].waitForExistence(timeout: 60), "The offline map wasn't saved")
        let favorite = app.buttons["Favorite"]
        favorite.tap()
        waitUntil("It isn't a favorite") { favorite.isSelected }
        saveMap("86-trail-saved")
        app.buttons["Open map"].tap()
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 10))
        saveMap("87-offline-map")
        app.buttons["Follow"].tap()
        XCTAssertTrue(app.buttons["Follow"].isSelected)
        saveMap("88-offline-map-here")
        // The page behind the map has the same button, for the same choice.
        let satellite = app.buttons.matching(identifier: "Satellite")
        satellite.allElementsBoundByIndex.first { $0.isHittable }?.tap()
        waitUntil("The satellite map didn't open") { satellite.firstMatch.isSelected }
        saveMap("88a-satellite")
        satellite.allElementsBoundByIndex.first { $0.isHittable }?.tap()
        waitUntil("The offline map didn't come back") { !satellite.firstMatch.isSelected }
        app.buttons["Close"].tap()

        hike(in: app)
    }

    /// Health only knows where a hike went. Its name comes from the trails.
    @MainActor func testNamesPastHikesAfterTheirTrails() {
        let app = launch(["-sample-runs", "-sample-trails"])
        waitUntilRead(app)
        openHiking(in: app)
        app.buttons["Favorites"].tap()
        XCTAssertTrue(app.staticTexts["No favorites"].waitForExistence(timeout: 10))
        app.buttons["Recent"].tap()
        app.buttons["Download New Hampshire"].tap()
        let recent = app.buttons.matching(identifier: "recent hike")
        let old = recent.matching(NSPredicate(format: "label CONTAINS 'Old Jackson Road'")).firstMatch
        XCTAssertTrue(old.waitForExistence(timeout: 60), "The hike has no name")
        XCTAssertTrue(rows(in: app).firstMatch.waitForExistence(timeout: 30))
        // A hike in New York has none.
        XCTAssertNotNil(recent.firstMatch.label.range(of: #"^Hike, [0-9.]+ (mi|km), "#, options: .regularExpression), recent.firstMatch.label)
        save("81-hiking")

        // It opens as the hike, which plays. Its trail is one tap further.
        old.tap()
        let replay = app.buttons["Replay"], trail = app.buttons["trail of hike"]
        XCTAssertTrue(replay.waitForExistence(timeout: 30), "The hike has no replay")
        XCTAssertEqual(trail.label, "Old Jackson Road")
        saveMap("96a-own-hike")
        play(replay, in: app)
        trail.tap()
        let own = app.buttons.matching(identifier: "own hike")
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 10))
        // The row can be behind the bar with the button, where it still counts as
        // one that takes taps.
        app.swipeUp()
        for _ in 0..<4 where !(own.firstMatch.exists && own.firstMatch.isHittable) { app.swipeUp() }
        XCTAssertEqual(own.count, 2)
        save("96-your-hikes")
        own.firstMatch.tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30), "The hike didn't open")
        for _ in 0..<3 {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
        }
        saveSomeAndLookBack(in: app)
    }

    /// Follows a hike from above, on the ground as it looks.
    @MainActor private func play(_ replay: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Satellite"].isSelected)
        replay.tap()
        let play = app.buttons["Play"], position = app.descendants(matching: .any)["Position"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Satellite"].firstMatch.isSelected)
        let start = position.value as? String
        play.tap()
        saveMap("96b-hike-replay")
        XCTAssertNotEqual(position.value as? String, start, "The replay stands still")
        app.buttons["Close"].tap()
        XCTAssertTrue(replay.waitForExistence(timeout: 10))
    }

    @MainActor func testRemovesATrailAndARegion() {
        let app = launch(["-sample-runs", "-sample-trails"])
        openHiking(in: app)
        app.buttons["Download New Hampshire"].tap()
        let row = rows(in: app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        waitUntil("The closest trail isn't first") { row.label == "Lost Pond Trail" }
        lookAtTheMap(in: app)
        row.tap()
        app.buttons["Download map"].tap()
        let saved = app.buttons["Offline map"]
        XCTAssertTrue(saved.waitForExistence(timeout: 60))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Saved trails stay without their region.
        openTrailMap(in: app)
        app.buttons["Regions"].tap()
        let remove = app.buttons["Remove New Hampshire"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        save("92-regions-saved")
        remove.tap()
        XCTAssertTrue(app.buttons["Download New Hampshire"].waitForExistence(timeout: 10))
        closeSheet(in: app)
        app.buttons["Back"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        waitUntil("Other trails are left") { self.rows(in: app).count == 1 }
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
        openHiking(in: app)
        // They come above the button, and move it away from the finger.
        XCTAssertTrue(app.buttons["recent hike"].firstMatch.waitForExistence(timeout: 60), "No hike was read")
        waitForReading(app)
        let download = app.buttons["Download New Hampshire"], row = rows(in: app).firstMatch
        for _ in 0..<4 where !(download.exists && download.isHittable) { app.swipeUp() }
        download.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        save("93-hiking-large-text")
        app.buttons["Filter"].tap()
        XCTAssertTrue(app.buttons["Hard"].waitForExistence(timeout: 5))
        save("94-trail-filter-large-text")
        app.buttons["Filter"].tap()
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        save("97-nearby-large-text")
        row.tap()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 10))
        saveMap("95-trail-large-text")
        lookAtTheWeather(in: app, screenshot: "95a-trail-weather-large-text")
    }

    @MainActor private func rows(in app: XCUIApplication) -> XCUIElementQuery { app.buttons.matching(identifier: "trail") }

    /// It is made up: snow tomorrow, with an alert.
    @MainActor private func lookAtTheWeather(in app: XCUIApplication, screenshot: String = "85a-trail-weather") {
        let days = app.buttons.matching(identifier: "weather day"), source = app.staticTexts["National Weather Service"]
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 10), "There is no weather")
        for _ in 0..<5 where !(source.exists && source.isHittable) { app.swipeUp() }
        XCTAssertTrue(days.element(boundBy: 0).isSelected)
        let next = days.element(boundBy: 1)
        XCTAssertTrue(next.label.contains("snow") && next.label.contains("70% chance"), next.label)
        next.tap()
        waitUntil("The next day didn't open") { next.isSelected }
        let alert = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Alert: Winter Storm Watch'")).firstMatch
        XCTAssertTrue(alert.exists)
        save(screenshot)
        for _ in 0..<5 { app.swipeDown() }
    }

    /// Taps beside it. A swipe could also scroll what is in it.
    @MainActor private func closeSheet(in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        // Until then it takes every tap.
        sleep(1)
    }

    @MainActor private func openTrailMap(in app: XCUIApplication) {
        let map = app.buttons["Trail map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        map.tap()
        XCTAssertTrue(app.buttons["Regions"].waitForExistence(timeout: 30))
    }

    @MainActor private func lookAtTheMap(in app: XCUIApplication) {
        openTrailMap(in: app)
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 30))
        saveMap("84-trail-map")
        // Goes down the middle, where it has to cross a trail.
        let map = app.maps.firstMatch, card = rows(in: app).firstMatch
        for step in 0..<11 where !card.exists {
            map.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.25 + 0.05 * Double(step))).tap()
            // Two quick taps would zoom in.
            _ = card.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(card.exists)
        saveMap("98-trail-map-card")
        // It goes back to the text field.
        app.buttons["Search"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.maps.firstMatch.exists)
        app.textFields["Trail or park"].typeText("\n")
        waitUntil("The keyboard stayed") { !app.keyboards.firstMatch.exists }
    }

    @MainActor private func search(in app: XCUIApplication) {
        let rows = rows(in: app), field = app.textFields["Trail or park"]
        field.tap()
        field.typeText("tuckerman rav")
        waitUntil("The name wasn't found") { rows.element(boundBy: 0).label.hasPrefix("Tuckerman Ravine") }
        XCTAssertFalse(app.buttons["Recent"].exists)
        save("82-trail-search")
        app.buttons["Clear"].tap()
        field.typeText("\n")
        waitUntil("The search didn't end") { rows.element(boundBy: 0).label == "Lost Pond Trail" }
    }

    @MainActor private func filter(in app: XCUIApplication) {
        let rows = rows(in: app), filter = app.buttons["Filter"], hard = app.buttons["Hard"]
        filter.tap()
        XCTAssertTrue(hard.waitForExistence(timeout: 5))
        hard.tap()
        XCTAssertTrue(hard.isSelected)
        waitUntil("The filter did nothing") { rows.element(boundBy: 0).exists && rows.element(boundBy: 0).label != "Lost Pond Trail" }
        save("83-trail-filter")
        hard.tap()
        app.buttons["Downloaded"].tap()
        XCTAssertTrue(app.staticTexts["No trails"].waitForExistence(timeout: 10))
        app.buttons["Downloaded"].tap()
        filter.tap()
        waitUntil("The filter stayed on") { rows.element(boundBy: 0).exists && rows.element(boundBy: 0).label == "Lost Pond Trail" }
    }

    /// With the map of a trail on the phone, its picture replaces the outline.
    @MainActor private func saveSomeAndLookBack(in app: XCUIApplication) {
        let row = rows(in: app).firstMatch
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        app.buttons["Download map"].tap()
        XCTAssertTrue(app.buttons["Offline map"].waitForExistence(timeout: 60))
        app.buttons["Favorite"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
        app.swipeDown()
        app.buttons["Favorites"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "favorite").firstMatch.waitForExistence(timeout: 10))
        // The phone draws the pictures.
        sleep(5)
        save("99-hiking-favorites")
        app.buttons["Recent"].tap()
        app.buttons["All past hikes"].tap()
        let hikes = app.buttons.matching(identifier: "hike")
        XCTAssertTrue(hikes.firstMatch.waitForExistence(timeout: 10))
        app.buttons["All"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Hikes: 5"].firstMatch.waitForExistence(timeout: 10))
        save("99a-past-hikes")
        // The run map starts with the runs, and this one with the hikes.
        app.buttons["Hike map"].tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.descendants(matching: .any)["On the map: 5"].firstMatch.waitForExistence(timeout: 30))
        saveMap("99b-hike-map")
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
