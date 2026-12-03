import XCTest

/// Runs against `ReplayPadTransport` (`-replay`), so no `CBPeripheralManager`
/// and no pad are needed. The replay runs eight times faster than real time.
@MainActor
final class ftmsLedgerUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func launch(speed: Int = 8) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-replay", "-replay-speed", String(speed)]
        app.launch()
        return app
    }

    private func finishOnboardingOnTheReplay(_ app: XCUIApplication) {
        let next = app.buttons["onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        next.tap()
        next.tap()
        next.tap()
        let pad = app.buttons["finder.pad"].firstMatch
        XCTAssertTrue(pad.waitForExistence(timeout: 6))
        pad.tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: next)
        wait(for: [enabled], timeout: 6)
        next.tap()
    }

    func testY5ReplayShowsTheSessionDeltaAndAnUnverifiedIncline() {
        let app = launch()
        finishOnboardingOnTheReplay(app)

        let unverified = app.staticTexts["walk.incline.unverified"].firstMatch
        XCTAssertTrue(unverified.waitForExistence(timeout: 10))
        XCTAssertEqual(unverified.label, "Not checked against the remote")
        XCTAssertTrue(app.descendants(matching: .any)["walk.incline"].firstMatch.exists)

        // The walk ends with the replay and is saved as 0.06 km, not the pad's 1.85 km.
        let last = app.descendants(matching: .any)["walk.last"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 30))
        let label = last.label.replacingOccurrences(of: ",", with: ".")
        XCTAssertTrue(label.contains("0.06 km"), label)
        XCTAssertFalse(label.contains("1.85"))
    }

    func testPracticeWalkAppearsInHistoryOnlyWhenIncluded() {
        let app = launch()
        finishOnboardingOnTheReplay(app)
        XCTAssertTrue(app.descendants(matching: .any)["walk.last"].firstMatch.waitForExistence(timeout: 30))

        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["No walks yet"].waitForExistence(timeout: 4))

        app.tabBars.buttons["Settings"].tap()
        let include = app.switches["settings.includePractice"]
        for _ in 0..<8 where !(include.exists && include.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(include.waitForExistence(timeout: 4))
        include.switches.firstMatch.exists ? include.switches.firstMatch.tap() : include.tap()

        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 4))
    }

    func testPadCheckRecordsTheReplayInFixtureFormat() {
        let app = launch(speed: 1)
        finishOnboardingOnTheReplay(app)

        app.tabBars.buttons["Settings"].tap()
        let padRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Walking pad'")).firstMatch
        XCTAssertTrue(padRow.waitForExistence(timeout: 4))
        padRow.tap()
        let padCheck = app.buttons["Pad Check"].firstMatch
        XCTAssertTrue(padCheck.waitForExistence(timeout: 4))
        padCheck.tap()

        let record = app.buttons["padcheck.record"].firstMatch
        for _ in 0..<6 where !(record.exists && record.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(record.waitForExistence(timeout: 4))
        record.tap()
        let stop = app.buttons["Stop Recording"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 4))
        sleep(3)
        stop.tap()
        XCTAssertTrue(app.staticTexts["Just saved"].waitForExistence(timeout: 4))
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'pad-'")).firstMatch
        XCTAssertTrue(saved.exists)
    }
}
