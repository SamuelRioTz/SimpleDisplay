import XCTest
@testable import SimpleDisplayCore

final class HeadlessGateTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "HeadlessGateTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func urlOutcome(requested: Bool, leavesNoVisibleDisplay: Bool) -> HeadlessGate.Outcome {
        HeadlessGate.outcome(
            leavesNoVisibleDisplay: leavesNoVisibleDisplay,
            isConfirmed: HeadlessGate.confirmsURLRequest(headlessRequested: requested, defaults: defaults)
        )
    }

    private func allowURLDisable() {
        defaults.set(true, forKey: "com.simpledisplay.allowHeadlessURLDisable")
    }

    func testUnsetSettingIsOff() {
        XCTAssertFalse(HeadlessGate.isURLDisableAllowed(in: defaults))
    }

    func testSettingIsReadFromTheExistingKey() {
        allowURLDisable()

        XCTAssertTrue(HeadlessGate.isURLDisableAllowed(in: defaults))
    }

    func testSettingOffRequestedOnLastVisibleStartsCountdownUnconfirmed() {
        let outcome = urlOutcome(requested: true, leavesNoVisibleDisplay: true)

        XCTAssertTrue(outcome.startsCountdown)
        XCTAssertFalse(outcome.persistsConfirmed)
        XCTAssertEqual(HeadlessGate.countdownSeconds, 15)
    }

    func testSettingOnRequestedOnLastVisibleSkipsCountdownAndPersistsConfirmed() {
        allowURLDisable()

        let outcome = urlOutcome(requested: true, leavesNoVisibleDisplay: true)

        XCTAssertFalse(outcome.startsCountdown)
        XCTAssertTrue(outcome.persistsConfirmed)
    }

    func testNotRequestedStartsCountdownWithSettingOff() {
        let outcome = urlOutcome(requested: false, leavesNoVisibleDisplay: true)

        XCTAssertTrue(outcome.startsCountdown)
        XCTAssertFalse(outcome.persistsConfirmed)
    }

    func testNotRequestedStartsCountdownWithSettingOn() {
        allowURLDisable()

        let outcome = urlOutcome(requested: false, leavesNoVisibleDisplay: true)

        XCTAssertTrue(outcome.startsCountdown)
        XCTAssertFalse(outcome.persistsConfirmed)
    }

    func testNotLastVisibleNeitherCountsDownNorPersistsConfirmed() {
        allowURLDisable()

        let outcome = urlOutcome(requested: true, leavesNoVisibleDisplay: false)

        XCTAssertFalse(outcome.startsCountdown)
        XCTAssertFalse(outcome.persistsConfirmed)
    }
}
