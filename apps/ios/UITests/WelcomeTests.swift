import XCTest

/// The first screen, which asks to agree to the terms.
final class WelcomeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testAsksBeforeAnythingElse() {
        let app = launch(["-sample-runs", "-ask-terms"])
        let agree = app.buttons["I agree"]
        XCTAssertTrue(agree.waitForExistence(timeout: 60), "Nobody asks")
        XCTAssertTrue(app.staticTexts["It can't call for help"].exists)
        XCTAssertFalse(app.buttons["Record run"].exists, "Someone can record before they agree")
        save("151-welcome")

        // An invite waits.
        guard let link = URL(string: "enzign-runner://join?addr=sample&code=OTHER") else { return XCTFail("No link") }
        app.open(link)
        XCTAssertTrue(agree.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Join"].exists, "Someone can join before they agree")
        agree.tap()
        XCTAssertTrue(app.buttons["Join"].waitForExistence(timeout: 20), "The invite is lost")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.buttons["Record run"].waitForExistence(timeout: 20))
        waitUntilRead(app)
        app.buttons["Settings"].tap()
        let privacy = app.descendants(matching: .any)["Privacy policy"].firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout: 10), "The settings don't have the pages")
        save("152-settings-pages")
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch(["-sample-runs", "-ask-terms", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        let agree = app.buttons["I agree"]
        XCTAssertTrue(agree.waitForExistence(timeout: 60))
        XCTAssertTrue(agree.isHittable, "The button is off the screen")
        save("153-welcome-large-text")
    }

    /// New terms must not cost anybody a run.
    @MainActor func testARunThatWasCutOffComesFirst() {
        let app = launch(["-sample-runs"])
        let record = app.buttons["Record run"]
        XCTAssertTrue(record.waitForExistence(timeout: 30))
        record.tap()
        let start = app.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        waitUntil("No GPS") { start.isEnabled }
        start.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        sleep(4)
        app.terminate()

        app.launchArguments = ["-sample-runs", "-keep-recordings", "-ask-terms"]
        app.launch()
        let resume = app.buttons["Resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30), "The run is hidden")
        resume.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10), "The run doesn't go on")
        app.buttons["Pause"].tap()
        let finish = app.buttons["Finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.press(forDuration: 1.5)
        let agree = app.buttons["I agree"]
        XCTAssertTrue(agree.waitForExistence(timeout: 30), "Nobody asks after the run")
        agree.tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 30), "The run didn't open")
    }
}
