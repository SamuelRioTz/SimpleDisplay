import Foundation

/// Decides what happens when a disable may leave this Mac with no visible
/// screen. Pure logic, so it can be unit-tested.
public enum HeadlessGate {

    /// UserDefaults key of the opt-in that lets `headless=true` from the
    /// `simpledisplay://` URL scheme skip the revert countdown.
    public static let allowURLDisableKey = "com.simpledisplay.allowHeadlessURLDisable"

    public static let countdownSeconds = 15

    public struct Outcome: Equatable {
        public let startsCountdown: Bool
        /// Only a confirmed headless disable may be re-applied on launch.
        public let persistsConfirmed: Bool
    }

    /// Off when the user never set it.
    public static func isURLDisableAllowed(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: allowURLDisableKey)
    }

    /// A URL command is unauthenticated, so its `headless` request counts as
    /// confirmation only when the user has allowed it.
    public static func confirmsURLRequest(headlessRequested: Bool, defaults: UserDefaults) -> Bool {
        headlessRequested && isURLDisableAllowed(in: defaults)
    }

    public static func outcome(leavesNoVisibleDisplay: Bool, isConfirmed: Bool) -> Outcome {
        Outcome(
            startsCountdown: leavesNoVisibleDisplay && !isConfirmed,
            persistsConfirmed: leavesNoVisibleDisplay && isConfirmed
        )
    }
}
