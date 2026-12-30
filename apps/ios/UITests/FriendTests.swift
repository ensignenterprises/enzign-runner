import XCTest

/// Sends a run to a friend, and looks at what friends sent.
final class FriendTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testChoosesWhatAFriendSees() {
        let app = launch(["-sample-runs"])
        let run = app.buttons.matching(identifier: "run").firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 60), "No runs")
        run.tap()
        let share = app.buttons["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 30), "The run didn't open")
        share.tap()
        let friend = app.buttons["Friend"]
        XCTAssertTrue(friend.waitForExistence(timeout: 10), "Nobody to choose")
        friend.tap()

        let name = app.textFields["Your name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "No place for a name")
        name.tap()
        name.typeText("Rae\n")
        let map = app.switches["Map"], flyover = app.switches["Flyover"]
        let hidden = app.descendants(matching: .any).matching(identifier: "locked").firstMatch
        XCTAssertEqual(map.value as? String, "0", "A run's map is off until it is chosen")
        let whole = distance(in: app)
        save("130-send-time")
        flyover.tapSwitch()
        waitUntil("A flyover needs the map") { map.value as? String == "1" }
        waitUntil("The numbers still tell how far the door is") { self.distance(in: app) != whole }
        XCTAssertTrue(hidden.waitForExistence(timeout: 5), "Nothing says what is hidden")
        XCTAssertEqual(hidden.label, "Start and finish")
        save("131-send-map")
        map.tapSwitch()
        waitUntil("The map is still in it") { self.distance(in: app) == whole }
        XCTAssertEqual(flyover.value as? String, "0")
        XCTAssertFalse(hidden.exists)
        app.buttons["Send to a friend"].tap()
        waitForShareSheet(in: app)
        save("138-send-sheet")
    }

    @MainActor func testComparesWithFriends() {
        let app = launch(["-sample-runs", "-sample-trails", "-sample-friends"])
        waitUntilRead(app)
        let friends = app.buttons["Friends"]
        XCTAssertTrue(friends.waitForExistence(timeout: 60), "No friends")
        save("132-running-friends")
        friends.tap()
        let outings = app.buttons.matching(identifier: "friend outing")
        XCTAssertTrue(outings.firstMatch.waitForExistence(timeout: 10), "They sent nothing")
        save("133-friends")
        app.buttons["Theo"].tap()
        waitUntil("Still shows everyone") { !outings.matching(NSPredicate(format: "label BEGINSWITH 'Maya'")).firstMatch.exists }
        outings.matching(NSPredicate(format: "label CONTAINS 'run'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 10), "The run didn't open")
        saveMap("134-friend-run")
        // A run was somewhere else, so it flies alone.
        fly(1, in: app, picture: "152-run-flyover")
        back(in: app)
        back(in: app)

        app.buttons["Records"].tap()
        let ranks = app.buttons.matching(identifier: "rank")
        XCTAssertTrue(ranks.firstMatch.waitForExistence(timeout: 10), "No friends in the records")
        XCTAssertEqual(ranks.count, 3)
        XCTAssertTrue(ranks.element(boundBy: 0).label.contains("Theo") && ranks.element(boundBy: 1).label.contains("You"), ranks.element(boundBy: 0).label)
        save("135-friend-records")
        app.buttons["Friends"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "record").firstMatch.waitForExistence(timeout: 5), "The own records are gone")
        back(in: app)

        openHiking(in: app)
        app.buttons["Download New Hampshire"].tap()
        let hike = app.buttons.matching(identifier: "recent hike").matching(NSPredicate(format: "label CONTAINS 'Old Jackson Road'")).firstMatch
        XCTAssertTrue(hike.waitForExistence(timeout: 90), "The hike has no name")
        hike.tap()
        let trail = app.buttons["trail of hike"]
        XCTAssertTrue(trail.waitForExistence(timeout: 30), "The hike didn't open")
        trail.tap()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 10), "The trail didn't open")
        waitUntil("No best times") { ranks.count == 3 }
        for _ in 0..<5 where !ranks.element(boundBy: 2).isHittable { app.swipeUp() }
        save("136-trail-best-times")
        XCTAssertTrue(ranks.element(boundBy: 0).label.contains("Theo") && ranks.element(boundBy: 1).label.contains("You"), ranks.element(boundBy: 0).label)
        let together = app.buttons["Fly together"]
        for _ in 0..<3 where !together.isHittable { app.swipeDown() }
        together.tap()
        lookAtTheFlyover(of: 3, in: app, picture: "153-fly-together")
        for _ in 0..<5 where !ranks.element(boundBy: 0).isHittable { app.swipeUp() }
        sleep(1)
        ranks.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 10), "The friend's hike didn't open")
        saveMap("137-friend-hike")
        fly(2, in: app, picture: "151-flyover")
    }

    @MainActor private func fly(_ count: Int, in app: XCUIApplication, picture: String) {
        let open = app.buttons["Flyover"]
        XCTAssertTrue(open.waitForExistence(timeout: 30), "No flyover")
        open.tap()
        lookAtTheFlyover(of: count, in: app, picture: picture)
    }

    /// Goes to somewhere in the middle, plays a bit, and closes it.
    @MainActor private func lookAtTheFlyover(of count: Int, in app: XCUIApplication, picture: String) {
        let flyers = app.descendants(matching: .any).matching(identifier: "flyer"), position = app.descendants(matching: .any)["Position"].firstMatch
        waitUntil("Not everybody flies") { flyers.count == count }
        position.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.8)).tap()
        if count > 1 {
            waitUntil("Nobody is behind") { (0..<count).contains { (flyers.element(boundBy: $0).value as? String)?.contains("behind") == true } }
        }
        if count > 2 { XCTAssertEqual(flyers.element(boundBy: 1).label, "You", "They aren't in the order of their times") }
        saveMap(picture)
        if count > 2 {
            let tilt = app.buttons["3D"]
            tilt.tap()
            saveMap("154-flyover-flat")
            tilt.tap()
            saveMap("155-flyover-tilted-again")
        }
        let before = position.value as? String
        app.buttons["Play"].tap()
        waitUntil("It doesn't play") { position.value as? String != before }
        if count > 2 {
            // Over the hills, and at once afterwards.
            sleep(3)
            save("156-flyover-playing")
        }
        app.buttons["Pause"].tap()
        app.buttons["Close"].tap()
        waitUntil("It doesn't close") { !flyers.firstMatch.exists }
    }

    /// The figure on the ticket, such as "6.13 mi".
    @MainActor private func distance(in app: XCUIApplication) -> String {
        // It is one element for the number and its unit.
        app.descendants(matching: .any)["ticket"].firstMatch.descendants(matching: .any)
            .matching(NSPredicate(format: "label ENDSWITH ' mi' OR label ENDSWITH ' km'")).firstMatch.label
    }

    @MainActor private func back(in app: XCUIApplication) { app.navigationBars.buttons.element(boundBy: 0).tap() }
}

extension XCUIElement {
    /// The label of a switch takes no taps.
    @MainActor fileprivate func tapSwitch() { coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
}
