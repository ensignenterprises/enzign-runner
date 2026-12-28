import XCTest

/// Draws a hike by tapping along real paths, changes it and gets it ready to
/// send. The map comes from files in the app, so it works without the web.
final class DrawingTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testDrawsNamesAndSharesAHike() {
        let app = launch(["-sample-runs", "-sample-trails"])
        openHiking(in: app)
        app.buttons["Download New Hampshire"].tap()
        let add = app.buttons["Add a hike"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        add.tap()
        let map = drawingMap(in: app), done = app.buttons["Done"], undo = app.buttons["Undo"]
        XCTAssertFalse(done.isEnabled)
        saveMap("100-draw-empty")

        // The phone is at the trailhead, in the middle of the map. The trail
        // to Lost Pond goes south from there.
        tap(map, east: 0, south: 0)
        waitUntil("The first tap did nothing") { undo.isEnabled }
        XCTAssertFalse(done.isEnabled)
        tap(map, east: 25, south: 150)
        waitUntil("The second tap did nothing") { done.isEnabled }
        saveMap("101-draw")
        undo.tap()
        waitUntil("Undo did nothing") { !done.isEnabled }
        tap(map, east: 25, south: 150)
        waitUntil("The path didn't come back") { done.isEnabled }
        done.tap()

        let save = app.buttons["Save"], name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "A hike needs a name")
        name.tap()
        name.typeText("Quiet Pond Walk\n")
        saveMap("102-name-hike")
        save.tap()
        XCTAssertTrue(app.staticTexts["Quiet Pond Walk"].waitForExistence(timeout: 10))
        // Otherwise nobody would find it among all trails.
        XCTAssertTrue(app.buttons["Favorite"].isSelected)
        saveMap("103-own-hike")
        share(in: app)
        change(in: app)
    }

    /// The way of a past hike, without the part that isn't on a path.
    @MainActor func testMakesATrailFromAHike() {
        let app = launch(["-sample-runs", "-sample-trails"])
        waitUntilRead(app)
        openHiking(in: app)
        app.buttons["Download New Hampshire"].tap()
        let hike = app.buttons.matching(identifier: "recent hike")
            .matching(NSPredicate(format: "label CONTAINS 'Old Jackson Road'")).firstMatch
        XCTAssertTrue(hike.waitForExistence(timeout: 90), "The hike has no name")
        hike.tap()
        let own = app.buttons.matching(identifier: "own hike").firstMatch
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 10), "The trail didn't open")
        // It can be behind the bar with the button.
        app.swipeUp()
        for _ in 0..<4 where !(own.exists && own.isHittable) { app.swipeUp() }
        // A tap on a page that still moves only stops it.
        sleep(1)
        own.tap()
        let make = app.buttons["Make a trail"]
        XCTAssertTrue(make.waitForExistence(timeout: 30), "The hike didn't open")
        make.tap()
        let map = drawingMap(in: app), done = app.buttons["Done"]
        waitUntil("The hike isn't on the map") { done.isEnabled }
        // Its start and finish are hidden, and the map says so.
        let value = map.value as? String ?? ""
        XCTAssertTrue(value.contains("Parts of the recording are left out"), value)
        // Up the road, as they set out, and not the way back down.
        XCTAssertFalse(value.contains(", 0 ft of climb"), value)
        saveMap("105-draw-from-hike")
        app.buttons["Close"].tap()
        let discard = app.buttons["Discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        XCTAssertTrue(make.waitForExistence(timeout: 10))
    }

    @MainActor private func drawingMap(in app: XCUIApplication) -> XCUIElement {
        let map = app.descendants(matching: .any)["drawing map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 60), "The map to draw on didn't load")
        // MapLibre takes a moment to draw.
        sleep(3)
        return map
    }

    /// In points from the middle.
    @MainActor private func tap(_ map: XCUIElement, east: CGFloat, south: CGFloat) {
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: east, dy: south)).tap()
        // A quick second tap would zoom in.
        sleep(1)
    }

    @MainActor private func share(in app: XCUIApplication) {
        app.buttons["Share"].tap()
        XCTAssertTrue(app.buttons["Friend"].waitForExistence(timeout: 10))
        save("104-share-hike")
        app.buttons["Everyone"].tap()
        XCTAssertTrue(app.buttons["GitHub"].waitForExistence(timeout: 10))
        saveMap("106-publish-hike")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
    }

    @MainActor private func change(in app: XCUIApplication) {
        app.buttons["Edit"].tap()
        _ = drawingMap(in: app)
        let done = app.buttons["Done"]
        waitUntil("The hike isn't on the map") { done.isEnabled }
        saveMap("107-edit-hike")
        app.buttons["Delete hike"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete hike'")).element(boundBy: 1)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let field = app.textFields["Trail or park"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("quiet pond")
        XCTAssertTrue(app.staticTexts["No trails"].waitForExistence(timeout: 10), "The hike is still there")
    }
}
