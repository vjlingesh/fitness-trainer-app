import SwiftData
import XCTest
@testable import FitnessTrainer

/// Reading a night out of the phone's health store without overwriting the person's own
/// account of their morning.
@MainActor
final class SleepImportTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() {
        container = nil
    }

    /// A fixed Wednesday, so the suite doesn't behave differently on the two days a year
    /// when a day is 23 or 25 hours long.
    private func today(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(
            from: DateComponents(year: 2026, month: 6, day: 10, hour: hour, minute: minute)
        )!
    }

    private func yesterday(_ hour: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -1, to: today(hour))!
    }

    // MARK: - The rules

    func testAnEmptyMorningTakesTheReading() {
        let filled = SleepImport.wakeToFill(
            recorded: nil, sleepAt: yesterday(23), fromHealth: today(6, 42), now: today(9)
        )
        XCTAssertEqual(filled, today(6, 42))
    }

    func testAStampAlreadyOnTheRowIsNeverOverwritten() {
        // The wake stamp is what everything movable in the day hangs off, and a stamp that
        // exists is the person's own account of their morning. There is also no field
        // telling a tap apart from an implied stamp, so "only replace an implied one" is
        // not a rule this could express even if it wanted to.
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: today(7, 15), sleepAt: yesterday(23), fromHealth: today(6, 42), now: today(9)
            )
        )
    }

    func testAnEmptyStoreChangesNothing() {
        XCTAssertNil(
            SleepImport.wakeToFill(recorded: nil, sleepAt: nil, fromHealth: nil, now: today(9))
        )
    }

    func testAReadingFromAnotherDayBelongsToAnotherRow() {
        // `SleepLog` is keyed by the morning a night ends on, so yesterday's wake written
        // against today reports a night that didn't happen.
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: nil, fromHealth: yesterday(7), now: today(9)
            )
        )
    }

    func testAWakeInTheFutureIsAClockDisagreementAndNotAMorning() {
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: yesterday(23), fromHealth: today(11), now: today(9)
            )
        )
    }

    func testAWakeAtOrBeforeTheBedtimeWouldMakeTheNightZeroOrNegative() {
        // `SleepLog.hours` is `wakeAt - sleepAt`, and a night of minus four hours is a
        // worse record than no night at all.
        let bedtime = today(1, 30)
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: bedtime, fromHealth: today(1), now: today(9)
            )
        )
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: bedtime, fromHealth: bedtime, now: today(9)
            )
        )
    }

    func testASmallHoursBedtimeStillAcceptsThisMorningsWake() {
        // A 00:30 bedtime files against *today's* row (`PlanDates.sleepWakeDay`), so the
        // reading it has to survive being compared against is on the same day as itself.
        XCTAssertEqual(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: today(0, 30), fromHealth: today(7, 10), now: today(9)
            ),
            today(7, 10)
        )
    }

    // MARK: - A real sample is not automatically a morning

    func testANightWakingIsNotAMorning() {
        // The one that matters. A ring records brief wakes all night, so a phone picked up
        // at 02:10 finds an asleep stretch ending 01:55 — later than a 23:30 bedtime, which
        // `sleepWakeDay` filed on *today's* row, and on the right day. Every other guard
        // passes. Without an hour bound the day is re-anchored to 01:55 and the reminder
        // queue rebuilt around it, which puts breakfast in the middle of the night.
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: yesterday(23), fromHealth: today(1, 55), now: today(2, 10)
            )
        )
    }

    func testAnAfternoonNapIsNotAMorning() {
        // Same failure at the other end, on a day nothing was tapped or ticked.
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: nil, fromHealth: today(15), now: today(16, 30)
            )
        )
    }

    func testTheWindowIsTheOneATickIsAlreadyTrustedIn() {
        // Borrowed at both ends rather than invented: 11:00 is `implyWake`'s, and 04:00 is
        // `PlanDates.sleepCutoffHour`, which already decides that earlier is still last night.
        XCTAssertEqual(SleepImport.earliestHour, PlanDates.sleepCutoffHour)
        XCTAssertNotNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: yesterday(23), fromHealth: today(4), now: today(9)
            )
        )
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: yesterday(23), fromHealth: today(3, 59), now: today(9)
            ),
            "before 04:00 is still last night"
        )
        XCTAssertNil(
            SleepImport.wakeToFill(
                recorded: nil, sleepAt: yesterday(23), fromHealth: today(11), now: today(12)
            ),
            "past 11:00 a reading says nothing about when the day started — same cost implyWake pays"
        )
    }

    // MARK: - Writing it

    func testFillingWritesTodaysRowAndSaysSo() {
        XCTAssertTrue(LogStore.fillWake(fromHealth: today(6, 42), now: today(9), in: context))
        XCTAssertEqual(LogStore.wakeTime(on: today(9), in: context), today(6, 42))
    }

    func testFillingATappedMorningWritesNothingAndSaysSo() {
        LogStore.markWake(at: today(7, 15), in: context)
        XCTAssertFalse(LogStore.fillWake(fromHealth: today(6, 42), now: today(9), in: context))
        XCTAssertEqual(
            LogStore.wakeTime(on: today(9), in: context), today(7, 15), "the tap stands"
        )
    }

    func testFillingRespectsLastNightsBedtimeOnTheSameRow() {
        LogStore.markSleep(at: today(1, 30), in: context)
        XCTAssertFalse(LogStore.fillWake(fromHealth: today(1), now: today(9), in: context))
        XCTAssertNil(LogStore.wakeTime(on: today(9), in: context))
    }

    func testFillingAnUnstampedMorningWithNothingWritesNoEmptyNight() {
        // "The store has nothing yet" is the normal answer — a ring writes when it syncs,
        // not when you get up — and this runs on every foreground. Creating the row anyway
        // puts an all-null night in the log export for every such morning.
        XCTAssertFalse(LogStore.fillWake(fromHealth: nil, now: today(9), in: context))
        let rows = (try? context.fetch(FetchDescriptor<SleepLog>())) ?? []
        XCTAssertTrue(rows.isEmpty)
    }

    // MARK: - The seam

    func testAStoreThatKnowsNothingIsWhatATestProcessHas() async {
        // Absence and refusal are the same thing here — HealthKit never says which — so
        // every caller has to behave the same way for both, and does, because every read is
        // a fill and never a requirement.
        let stub = StubHealthReader()
        XCTAssertFalse(stub.isAvailable)
        await stub.requestReadAccess()
        let wake = await stub.wakeTime(endingOn: .now)
        XCTAssertNil(wake)
    }

    func testTheSeamAnswersPerNightAndNotPerAsk() async {
        // Keyed by the morning a night ends on, the way the real one is — so asking for the
        // wrong day gets nothing rather than yesterday's answer.
        let stub = StubHealthReader(
            isAvailable: true,
            nights: [PlanDates.isoDay.string(from: today(9)): today(6, 42)]
        )
        let wake = await stub.wakeTime(endingOn: today(9))
        XCTAssertEqual(wake, today(6, 42))
        let other = await stub.wakeTime(endingOn: yesterday(9))
        XCTAssertNil(other)
    }
}
