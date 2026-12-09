import XCTest
@testable import SimpleDisplayCore

final class OrphanIdentityTests: XCTestCase {

    private typealias Persisted = OrphanIdentity.Persisted

    func testLiveUUIDWins() {
        let uuid = OrphanIdentity.uuid(
            forOrphanID: 2, liveUUID: "LIVE",
            persisted: [Persisted(uuid: "A", lastKnownID: 2, isDisabled: true)],
            shownUUIDs: []
        )
        XCTAssertEqual(uuid, "LIVE")
    }

    func testSingleDisabledEntryAtThatIDIsAdopted() {
        let uuid = OrphanIdentity.uuid(
            forOrphanID: 2, liveUUID: nil,
            persisted: [
                Persisted(uuid: "A", lastKnownID: 2, isDisabled: true),
                Persisted(uuid: "B", lastKnownID: 3, isDisabled: true),
            ],
            shownUUIDs: []
        )
        XCTAssertEqual(uuid, "A")
    }

    func testTwoIdenticalMonitorsUnderOneIDAreAmbiguous() {
        let uuid = OrphanIdentity.uuid(
            forOrphanID: 2, liveUUID: nil,
            persisted: [
                Persisted(uuid: "DELL-1", lastKnownID: 2, isDisabled: true),
                Persisted(uuid: "DELL-2", lastKnownID: 2, isDisabled: true),
            ],
            shownUUIDs: []
        )
        XCTAssertNil(uuid)
    }

    func testEntryAlreadyShownIsNotAdopted() {
        // DELL-2 is live under its own row, so only DELL-1 can be the orphan.
        let uuid = OrphanIdentity.uuid(
            forOrphanID: 2, liveUUID: nil,
            persisted: [
                Persisted(uuid: "DELL-1", lastKnownID: 2, isDisabled: true),
                Persisted(uuid: "DELL-2", lastKnownID: 2, isDisabled: true),
            ],
            shownUUIDs: ["DELL-2"]
        )
        XCTAssertEqual(uuid, "DELL-1")
    }

    func testEnabledEntryIsNotAdopted() {
        let uuid = OrphanIdentity.uuid(
            forOrphanID: 2, liveUUID: nil,
            persisted: [Persisted(uuid: "A", lastKnownID: 2, isDisabled: false)],
            shownUUIDs: []
        )
        XCTAssertNil(uuid)
    }

    func testNoEntryAtThatID() {
        let uuid = OrphanIdentity.uuid(
            forOrphanID: 7, liveUUID: nil,
            persisted: [Persisted(uuid: "A", lastKnownID: 2, isDisabled: true)],
            shownUUIDs: []
        )
        XCTAssertNil(uuid)
    }
}
