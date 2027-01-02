import XCTest

/// Records a made-up run that is 20 times as fast as real life.
final class RecordTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testRecordsARun() {
        let app = launch(["-sample-runs", "-sample-watch"])
        startRun(in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Heart rate: 143 bpm")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Active calories: ")).firstMatch.exists)
        saveMap("20-live")

        app.buttons["Lock touch"].tap()
        XCTAssertTrue(app.buttons["Unlock"].waitForExistence(timeout: 5))
        // Touches the spot, because the button itself no longer takes taps.
        app.buttons["Pause"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(app.buttons["Resume"].waitForExistence(timeout: 2), "A locked screen reacted to a touch")
        app.buttons["Unlock"].press(forDuration: 1.5)

        app.buttons["Pause"].tap()
        let finish = app.buttons["Finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        save("21-paused")
        finish.tap()
        XCTAssertTrue(finish.exists, "A short tap finished the run")
        finish.press(forDuration: 1.5)

        // The finished run opens, and is in the list with the two others.
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30))
        saveMap("22-recorded-run")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons.matching(identifier: "run").element(boundBy: 2).waitForExistence(timeout: 10))
        save("23-list")
    }

    @MainActor func testAnInterruptedRunCanGoOn() {
        let app = launch(["-sample-runs"])
        startRun(in: app)
        app.terminate()

        app.launchArguments = ["-sample-runs", "-keep-recordings"]
        app.launch()
        let resume = app.buttons["Resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30))
        save("24-interrupted")
        resume.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
    }

    @MainActor func testAThrownAwayRunIsGone() {
        let app = launch(["-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        startRun(in: app)
        save("25-live-large-text")
        app.buttons["Pause"].tap()
        let discard = app.buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        let confirm = app.buttons["Discard run"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        save("26-discard")
        confirm.tap()
        XCTAssertTrue(app.buttons["Record run"].waitForExistence(timeout: 10))

        // It doesn't come back as an interrupted run either.
        app.terminate()
        app.launchArguments.append("-keep-recordings")
        app.launch()
        XCTAssertTrue(app.buttons["Record run"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Resume"].waitForExistence(timeout: 5))
    }

    /// Leaves a run going, about two minutes in.
    @MainActor private func startRun(in app: XCUIApplication) {
        let record = app.buttons["Record run"]
        XCTAssertTrue(record.waitForExistence(timeout: 30))
        record.tap()
        let start = app.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        saveMap("19-ready")
        start.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        sleep(8)
    }
}
