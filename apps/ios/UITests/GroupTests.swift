import XCTest

/// Hosts and joins a made-up group. It answers on the phone itself, but signs and
/// locks like a real one.
final class GroupTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testHostsAGroup() {
        let app = launch(["-sample-runs"])
        waitUntilRead(app)
        join(with: "HOST", in: app)

        // The host comes in at once, and has what the others did.
        let ranks = app.descendants(matching: .any).matching(identifier: "rank")
        waitUntil("No leaderboard") { ranks.count == 3 }
        // The host can be first when distances tie. Check what arrived in Recent directly.
        let received = app.buttons.matching(identifier: "friend outing").firstMatch
        XCTAssertTrue(received.waitForExistence(timeout: 10), "Nothing came from the others")
        XCTAssertTrue(received.label.contains("Theo") || received.label.contains("Maya"), received.label)
        checkWidth(of: ranks.element(boundBy: 0), in: app)
        XCTAssertTrue(app.buttons["news"].label.contains("Sam wants to join"), "The host doesn't see who waits")
        save("140-group")
        ranks.matching(NSPredicate(format: "label CONTAINS %@", "Maya")).firstMatch.tap()
        let run = app.buttons.matching(identifier: "friend outing").matching(NSPredicate(format: "label CONTAINS %@", "Maya")).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Longest run"].exists)
        save("150-group-member")
        if !run.isHittable { app.swipeUp() }
        run.tap()
        waitUntil("Run did not open") { !run.exists }
        back(in: app)
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        back(in: app)
        app.buttons["Hikes"].tap()
        app.buttons["Climb"].tap()
        save("141-group-hikes")

        app.buttons["People"].tap()
        let invite = app.buttons["Invite"]
        XCTAssertTrue(invite.waitForExistence(timeout: 10), "The host can't invite")
        invite.tap()
        let code = app.descendants(matching: .any)["Invite code"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 20), "No code")
        save("142-group-invite")
        let letIn = app.buttons["Let Sam in"]
        for _ in 0..<3 where !letIn.isHittable { app.swipeUp() }
        letIn.tap()
        waitUntil("Sam still waits") { !letIn.exists }
        XCTAssertTrue(app.staticTexts["Sam"].waitForExistence(timeout: 10), "Sam isn't in")
        save("143-group-people")
        app.buttons["Change your name"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Nobody can change their name")
        replaceName("Rae", with: "Raelyn", in: field)
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Raelyn"].waitForExistence(timeout: 10), "The new name doesn't show")
        back(in: app)

        app.buttons["What I share"].tap()
        let runMap = app.switches["Map, runs"], hikeMap = app.switches["Map, hikes"]
        XCTAssertTrue(runMap.waitForExistence(timeout: 10), "Nothing to choose")
        XCTAssertEqual(runMap.value as? String, "0", "A run's map is off until it is chosen")
        XCTAssertEqual(hikeMap.value as? String, "1", "A hike shows its trail")
        // One person gets more than the others.
        app.buttons.matching(identifier: "receiver").matching(NSPredicate(format: "label == 'Theo'")).firstMatch.tap()
        app.switches["Flyover, runs"].tap()
        waitUntil("A flyover needs the map") { runMap.value as? String == "1" }
        save("144-group-share")
        app.buttons.matching(identifier: "receiver").matching(NSPredicate(format: "label == 'Group'")).firstMatch.tap()
        waitUntil("Everybody got it") { runMap.value as? String == "0" }
        back(in: app)
        back(in: app)
        let row = app.buttons["group"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The first page doesn't show the group")
        save("145-running-group")

        app.buttons["Settings"].tap()
        let edit = app.buttons["Change your name"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        XCTAssertEqual(edit.value as? String, "Raelyn")
        edit.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        replaceName("Raelyn", with: "Robin", in: field)
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(wait(10) { edit.value as? String == "Robin" }, "Settings showed \(edit.value as? String ?? "no name")")
        save("145-settings-name")
        app.swipeDown(velocity: .fast)
        waitUntil("Settings stayed open") { !edit.exists }
        row.tap()
        app.buttons["People"].tap()
        XCTAssertTrue(app.staticTexts["Robin"].waitForExistence(timeout: 10))
    }

    @MainActor private func replaceName(_ old: String, with new: String, in field: XCUIElement) {
        XCTAssertEqual(field.value as? String, old)
        // The alert can select the whole name or put the cursor at the end.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + new)
        XCTAssertEqual(field.value as? String, new)
    }

    @MainActor func testWaitsForTheHost() {
        let app = launch(["-sample-runs"])
        waitUntilRead(app)
        join(with: "OTHER", in: app)
        XCTAssertTrue(app.staticTexts["Waiting for the host"].waitForExistence(timeout: 10), "Nobody waits")
        save("146-group-waiting")
        let ranks = app.descendants(matching: .any).matching(identifier: "rank")
        XCTAssertTrue(wait(40) { ranks.count == 3 }, "The host's yes didn't arrive")
        // Only the host invites.
        app.buttons["People"].tap()
        XCTAssertTrue(app.buttons["Leave group"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Invite"].exists)
        app.buttons["Leave group"].tap()
        app.buttons["Leave"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Friends"].waitForExistence(timeout: 20), "The group is still there")
        XCTAssertFalse(app.buttons["group"].exists)
        // They change their mind.
        join(with: "OTHER", in: app)
        XCTAssertTrue(wait(40) { ranks.count == 3 }, "Nobody can come back")
    }

    @MainActor func testLargeTextStillFits() {
        let app = launch(["-sample-runs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(app.buttons["Hiking"].waitForExistence(timeout: 120))
        join(with: "HOST", in: app, picture: "147-join-group-large-text")
        let ranks = app.descendants(matching: .any).matching(identifier: "rank")
        waitUntil("No leaderboard") { ranks.count == 3 }
        checkWidth(of: ranks.element(boundBy: 0), in: app)
        save("148-group-large-text")
        app.buttons["What I share"].tap()
        XCTAssertTrue(app.switches["Time, runs"].waitForExistence(timeout: 10), "Nothing to choose")
        save("149-group-share-large-text")
        back(in: app)
        app.buttons["People"].tap()
        XCTAssertTrue(app.buttons["Invite"].waitForExistence(timeout: 10), "The host can't invite")
        save("150-group-people-large-text")
    }

    /// As if the camera had read the code.
    @MainActor private func join(with code: String, in app: XCUIApplication, picture: String = "139-join-group") {
        guard let link = URL(string: "enzign-runner://join?addr=sample&code=\(code)") else { return XCTFail("No link") }
        app.open(link)
        let name = app.textFields["Your name"]
        XCTAssertTrue(name.waitForExistence(timeout: 20), "The invite didn't open")
        // The second time, it is there already.
        if name.value as? String != "Rae" {
            name.tap()
            name.typeText("Rae\n")
        }
        XCTAssertTrue(app.staticTexts["Runs and hikes from today on go to this group automatically"].exists, "Nobody says that joining shares")
        save(picture)
        XCTAssertTrue(app.buttons["Join"].isHittable, "Join is off the screen")
        app.buttons["Join"].tap()
    }

    @MainActor private func checkWidth(of row: XCUIElement, in app: XCUIApplication) {
        XCTAssertGreaterThan(row.frame.width, app.frame.width * 0.85, "The ranking doesn't fill the page")
    }

    @MainActor private func back(in app: XCUIApplication) { app.navigationBars.buttons.element(boundBy: 0).tap() }
}
