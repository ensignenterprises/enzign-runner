import XCTest

/// The home and records screens with months of made-up runs.
final class HomeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testMonthsOfRuns() {
        let app = launch(["-many-sample-runs"])
        XCTAssertTrue(app.buttons["Records"].waitForExistence(timeout: 60))
        save("30-home-reading")
        waitUntilRead(app)
        save("31-home")
        for name in ["Month", "Year", "All"] {
            let period = app.buttons[name]
            period.tap()
            XCTAssertTrue(period.isSelected)
            save("32-home-\(name.lowercased())")
        }
        lookBack(in: app)
        app.buttons["Week"].tap()
        setGoal(in: app)

        app.buttons["Records"].tap()
        let records = app.buttons.matching(identifier: "record")
        XCTAssertTrue(records.element(boundBy: 4).waitForExistence(timeout: 10))
        markARace(records.element(boundBy: 4), in: app)
        rejectAndRestore(records, in: app)

        records.element(boundBy: 3).tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30))
        let record = app.buttons["Record over 5 km"]
        XCTAssertTrue(record.isSelected)
        saveMap("38-record-on-map")
        record.tap()
        XCTAssertFalse(record.isSelected)
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch(["-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        waitUntilRead(app)
        save("40-home-large-text")
        let goal = app.buttons["Set a weekly goal"], records = app.buttons["Records"]
        for _ in 0..<4 where !goal.isHittable { app.swipeUp() }
        goal.tap()
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 5))
        save("41-goal-large-text")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Weekly goal"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !records.isHittable { app.swipeUp() }
        save("42-home-large-text-below")
        records.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "record").firstMatch.waitForExistence(timeout: 10))
        save("43-records-large-text")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let recap = app.buttons["recap"]
        XCTAssertTrue(recap.waitForExistence(timeout: 10))
        for _ in 0..<4 where !recap.isHittable { app.swipeDown() }
        recap.tap()
        let send = app.buttons["Send"]
        XCTAssertTrue(send.waitForExistence(timeout: 30))
        save("78-recap-large-text")
        XCTAssertTrue(app.descendants(matching: .any)["best"].exists)
        send.tap()
        sleep(2)
        save("79-recap-send")
    }

    /// From the sum of everything, which opens this year.
    @MainActor private func lookBack(in app: XCUIApplication) {
        app.buttons["recap"].tap()
        let send = app.buttons["Send"], earlier = app.buttons["Earlier"], later = app.buttons["Later"]
        XCTAssertTrue(send.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Year"].isSelected)
        XCTAssertFalse(app.maps.firstMatch.exists)
        let before = NSPredicate(format: "label CONTAINS 'the year before'")
        XCTAssertTrue(app.descendants(matching: .any).matching(before).firstMatch.exists)
        // The best of the year is a record from training, so its time is an estimate.
        let best = app.descendants(matching: .any)["best"].firstMatch
        XCTAssertEqual((best.value as? String)?.hasPrefix("about "), true)
        save("74-recap-year")

        XCTAssertFalse(later.isEnabled)
        earlier.tap()
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        XCTAssertTrue(later.isEnabled)
        save("75-recap-year-before")
        later.tap()
        for name in ["Month", "Week"] {
            app.buttons[name].tap()
            XCTAssertTrue(app.buttons[name].isSelected)
            XCTAssertTrue(send.waitForExistence(timeout: 10))
            save("\(name == "Month" ? 76 : 77)-recap-\(name.lowercased())")
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Records"].waitForExistence(timeout: 10))
    }

    @MainActor private func setGoal(in app: XCUIApplication) {
        app.buttons["Set a weekly goal"].tap()
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        let number = app.descendants(matching: .any)["Weekly goal"].firstMatch, before = number.value as? String
        more.tap()
        more.tap()
        app.buttons["Less"].tap()
        XCTAssertNotEqual(number.value as? String, before)
        save("33-goal")
        app.buttons["Save"].tap()
        let goal = app.buttons["Weekly goal"]
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        XCTAssertEqual((goal.value as? String)?.contains("weeks in a row"), true)
        save("34-home-goal")
    }

    @MainActor private func markARace(_ record: XCUIElement, in app: XCUIApplication) {
        save("35-records")
        XCTAssertEqual((record.value as? String)?.hasPrefix("Training, about"), true)
        choose("Race", for: record, in: app)
        XCTAssertEqual((record.value as? String)?.hasPrefix("Race, "), true)
        save("36-race")
    }

    @MainActor private func rejectAndRestore(_ records: XCUIElementQuery, in app: XCUIApplication) {
        let fastest = records.element(boundBy: 0), before = fastest.value as? String
        choose("Wrong", for: fastest, in: app)
        XCTAssertNotEqual(fastest.value as? String, before)
        let wrong = app.buttons["Wrong records"]
        XCTAssertTrue(wrong.waitForExistence(timeout: 5))
        wrong.tap()
        let rejected = app.buttons.matching(identifier: "rejected").firstMatch
        XCTAssertTrue(rejected.waitForExistence(timeout: 5))
        save("37-wrong-record")
        rejected.tap()
        // Let the list settle.
        sleep(1)
        XCTAssertFalse(wrong.exists)
        XCTAssertEqual(fastest.value as? String, before)
    }

    /// From the menu that a long press opens.
    @MainActor private func choose(_ name: String, for record: XCUIElement, in app: XCUIApplication) {
        record.press(forDuration: 1.2)
        let choice = app.buttons[name]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        // The menu closes with an animation.
        sleep(1)
    }
}
