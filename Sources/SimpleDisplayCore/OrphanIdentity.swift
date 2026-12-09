import Foundation

/// Recovers the persisted UUID of a disabled display that has no ghost row.
///
/// `CGDisplayCreateUUIDFromDisplayID` can return nil for a display disabled
/// through `CGSConfigureDisplayEnabled`, so such a row may only carry its ID.
/// Without a UUID, re-enabling it cannot clear its persisted disabled flag, and
/// the app disables it again on the next wake or launch. When exactly one
/// persisted disabled entry was last seen at that ID, it is this display.
///
/// Decision logic only, with no CoreGraphics dependency, so it can be unit-tested.
public enum OrphanIdentity {

    /// A persisted display state, reduced to what the match needs.
    public struct Persisted: Hashable {
        public let uuid: String
        public let lastKnownID: UInt32?
        public let isDisabled: Bool

        public init(uuid: String, lastKnownID: UInt32?, isDisabled: Bool) {
            self.uuid = uuid
            self.lastKnownID = lastKnownID
            self.isDisabled = isDisabled
        }
    }

    /// The UUID to address the orphan row by, or nil when it cannot be told
    /// apart. An ambiguous match (two identical monitors persisted under one
    /// ID) returns nil: clearing the wrong entry would re-enable the other one.
    public static func uuid(
        forOrphanID id: UInt32,
        liveUUID: String?,
        persisted: [Persisted],
        shownUUIDs: Set<String>
    ) -> String? {
        if let liveUUID { return liveUUID }
        let candidates = persisted.filter {
            $0.isDisabled && $0.lastKnownID == id && !shownUUIDs.contains($0.uuid)
        }
        return candidates.count == 1 ? candidates[0].uuid : nil
    }
}
