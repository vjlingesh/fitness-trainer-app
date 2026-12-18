import SwiftData
import XCTest
@testable import FitnessTrainer

/// Logging Thursday's session on Friday morning must record it against Thursday. Getting
/// this wrong is quiet and permanent: the sets are there, on the wrong day, and every view
/// that groups by date inherits the error.
@MainActor
final class BackfillTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: SessionLog.self, SetLog.self, ExerciseNote.self,
            SupplementTick.self, MealTick.self, ReminderPreference.self, SleepLog.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() { container = nil }

    private func at(_ day: Int, _ hour: Int) -> Date {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 7; parts.day = day; parts.hour = hour
        return Calendar.current.date(from: parts)!
    }

    private let squat = Exercise(
        id: "goblet_squat", name: "Goblet Squat", muscles: ["quads"], pattern: "squat",
        gym: "", home: "", prehabFor: [], homeEquipment: [], notes: ""
    )

    func testASetLoggedTheNextMorningLandsOnTheSessionsDay() {
        let thursday = at(30, 9)
        let session = LogStore.session(
            for: thursday, title: "Lower B", kind: "strength", muscles: ["quads"], in: context
        )!

        // Entered on Friday at 08:00.
        LogStore.addSet(
            to: session, exercise: squat, weight: 95, reps: 8, in: context, now: at(31, 8)
        )

        let sets = LogStore.sets(for: session, in: context)
        XCTAssertEqual(sets.count, 1)
        XCTAssertTrue(
            Calendar.current.isDate(sets[0].date, inSameDayAs: thursday),
            "the set belongs to Thursday, not to when it was typed"
        )
    }

    func testASetLoggedTheSameDayKeepsTheRealClockTime() {
        let session = LogStore.session(
            for: at(30, 9), title: "Lower B", kind: "strength", muscles: ["quads"], in: context
        )!
        let typedAt = at(30, 17)
        LogStore.addSet(to: session, exercise: squat, weight: 95, reps: 8, in: context, now: typedAt)

        XCTAssertEqual(LogStore.sets(for: session, in: context)[0].date, typedAt)
    }

    func testBackfillingDoesNotDisturbTheDayItWasEnteredOn() {
        let thursday = LogStore.session(
            for: at(30, 9), title: "Lower B", kind: "strength", muscles: ["quads"], in: context
        )!
        let friday = LogStore.session(
            for: at(31, 9), title: "Upper", kind: "strength", muscles: ["lats"], in: context
        )!

        LogStore.addSet(to: thursday, exercise: squat, weight: 95, reps: 8, in: context, now: at(31, 8))
        LogStore.addSet(to: friday, exercise: squat, weight: 100, reps: 5, in: context, now: at(31, 9))

        XCTAssertEqual(LogStore.sets(for: thursday, in: context).count, 1)
        XCTAssertEqual(LogStore.sets(for: friday, in: context).count, 1)
        XCTAssertEqual(LogStore.sets(for: friday, in: context)[0].weight, 100)
    }

    func testOpeningAPastDayFindsThatDaysSessionRatherThanCreatingAnother() {
        let thursday = at(30, 9)
        let first = LogStore.session(
            for: thursday, title: "Lower B", kind: "strength", muscles: ["quads"], in: context
        )!
        let reopened = LogStore.session(
            for: at(30, 20), title: "Lower B", kind: "strength", muscles: ["quads"], in: context
        )!

        XCTAssertEqual(first.id, reopened.id, "same day, same session row")
        let all = (try? context.fetch(FetchDescriptor<SessionLog>())) ?? []
        XCTAssertEqual(all.count, 1)
    }

    func testTheHistoryUsedByTheEngineFollowsTheBackfilledDate() {
        let thursday = at(30, 9)
        let session = LogStore.session(
            for: thursday, title: "Lower B", kind: "strength", muscles: ["quads"], in: context
        )!
        session.done = true
        try? context.save()

        let logs = (try? context.fetch(FetchDescriptor<SessionLog>())) ?? []
        let history = SessionResolver.history(from: logs, since: at(27, 0))
        XCTAssertEqual(history.count, 1)
        XCTAssertTrue(Calendar.current.isDate(history[0].date, inSameDayAs: thursday))
    }
}
