import Foundation

/// What this app reads out of the phone's health store.
///
/// A protocol for the same reason `HTTPTransport` is one: HealthKit does not exist in a unit
/// test process, so without a seam none of this is testable and the rules end up inside a
/// view where nothing can reach them. `HealthKitReader` is the real one; `StubHealthReader`
/// is what the tests and previews get.
///
/// **Read-only, and that is a design decision rather than a stage.** Nothing here is the
/// source of truth for any of these numbers — the ring and the scale write them, Health
/// stores them — and one-way flow halves the permission surface and removes every
/// deduplication question against the platform's own fitness apps.
///
/// One integration, not three: RingConn's app and VeSync's both already deposit into Apple
/// Health, which is how they are designed to be read. Neither publishes an on-device API
/// worth building against, and a direct integration would be a second copy of work Health
/// already does that breaks when a vendor changes a private endpoint.
protocol HealthReader: Sendable {

    /// Whether there is a health store on this device at all. False on some iPads, and
    /// false in a test process.
    var isAvailable: Bool { get }

    /// Ask for the read permissions this app uses.
    ///
    /// Returns nothing, because there is nothing true to return. HealthKit deliberately
    /// never reveals whether *read* access was refused — telling an app a type was denied is
    /// itself a disclosure about the person — so absence of data and refusal of data are one
    /// answer. The app behaves identically for both, because every read here is a fill and
    /// never a requirement, and a `Bool` here would only be a value callers were invited to
    /// misread as "granted".
    func requestReadAccess() async

    /// When the wearer woke, for the night ending on `day`, or nil if the store has nothing.
    ///
    /// The end of the last asleep stretch of that night rather than the first waking sample:
    /// a ring records brief wakes throughout a night and the app is asking when the night
    /// finished.
    func wakeTime(endingOn day: Date) async -> Date?
}

/// A health store that knows nothing, which is what a test process and a preview have.
///
/// Also the honest stand-in on a device where the capability is missing: every caller
/// already has to handle "the store has nothing to say", because that is indistinguishable
/// from permission having been refused.
struct StubHealthReader: HealthReader {
    var isAvailable = false
    /// What the store holds, keyed by the morning a night ends on — so a test can ask for
    /// the wrong day and get nothing, the way the real one behaves.
    var nights: [String: Date] = [:]

    func requestReadAccess() async {}

    func wakeTime(endingOn day: Date) async -> Date? {
        nights[PlanDates.isoDay.string(from: day)]
    }
}
