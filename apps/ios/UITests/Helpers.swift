import XCTest

/// Saves what was on the screen when a test failed, next to the other pictures.
private final class FailurePictures: NSObject, XCTestObservation {
    @MainActor static let shared: FailurePictures = {
        let pictures = FailurePictures()
        XCTestObservationCenter.shared.addTestObserver(pictures)
        return pictures
    }()

    func testCase(_ testCase: XCTestCase, didRecord issue: XCTIssue) {
        // Such as "-[TrailTests testLargeTextStillFits]".
        let name = testCase.name.filter { $0.isLetter || $0.isNumber || $0 == " " }.replacingOccurrences(of: " ", with: "-")
        // XCTest reports to observers on the main thread.
        MainActor.assumeIsolated { savePicture("failed-\(name)") }
    }
}

/// Goes to the folder CI uploads, when there is one.
@MainActor private func savePicture(_ name: String) {
    guard let folder = ProcessInfo.processInfo.environment["SCREENSHOTS"] else { return }
    let file = URL(filePath: folder).appending(path: "\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
}

extension XCTestCase {
    @MainActor func launch(_ arguments: [String]) -> XCUIApplication {
        _ = FailurePictures.shared
        let app = XCUIApplication()
        // The phone remembers the theme that another test chose.
        app.launchArguments = ["-theme", "ember"] + arguments
        app.launch()
        return app
    }

    /// The records push the list down once every run is read.
    @MainActor func waitUntilRead(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Records"].waitForExistence(timeout: 60), "No run was read")
        waitForReading(app)
    }

    /// Until then the bar at the bottom is higher, and can cover a button.
    @MainActor func waitForReading(_ app: XCUIApplication) {
        let reading = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Reading runs'")).firstMatch
        XCTAssertTrue(wait(180) { !reading.exists }, "Still reading runs")
    }

    /// The other page of the first screen.
    @MainActor func openHiking(in app: XCUIApplication) {
        let tab = app.buttons["Hiking"]
        // Health can take a while to start on a new simulator.
        XCTAssertTrue(tab.waitForExistence(timeout: 120))
        tab.tap()
        XCTAssertTrue(tab.isSelected)
        XCTAssertTrue(app.textFields["Trail or park"].waitForExistence(timeout: 10))
    }

    /// Goes to one of the first two pages. While another page still closes, a tap can
    /// get lost.
    @MainActor func choose(_ tab: String, in app: XCUIApplication) {
        let button = app.buttons[tab]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        for _ in 0..<5 where !button.isSelected {
            button.tap()
            _ = wait(2) { button.isSelected }
        }
        XCTAssertTrue(button.isSelected, "\(tab) didn't open")
    }

    /// While a replay plays, a tap can take a moment to show.
    @MainActor func waitUntil(_ what: String, _ isTrue: () -> Bool) {
        XCTAssertTrue(wait(10, until: isTrue), what)
    }

    /// Apple's own sheet. It has another name in some versions of iOS, and the
    /// first one on a new simulator takes a while.
    @MainActor func waitForShareSheet(in app: XCUIApplication) {
        let isOpen = wait(40) {
            app.otherElements["ActivityListView"].exists || app.navigationBars["UIActivityContentView"].exists || app.collectionViews.firstMatch.exists
        }
        XCTAssertTrue(isOpen, "The share sheet didn't open")
    }

    /// Stops asking once it is true, because every question keeps the app busy.
    @MainActor func wait(_ seconds: Int, until isTrue: () -> Bool) -> Bool {
        for _ in 0..<seconds * 2 {
            if isTrue() { return true }
            usleep(500_000)
        }
        return isTrue()
    }

    @MainActor func save(_ name: String) {
        // Let animations finish.
        sleep(1)
        savePicture(name)
    }

    /// Gives Apple's map images time to load. They can differ between runs, so
    /// nothing checks them.
    @MainActor func saveMap(_ name: String) {
        sleep(4)
        save(name)
    }
}
