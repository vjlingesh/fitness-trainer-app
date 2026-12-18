import Foundation
import XCTest
@testable import FitnessTrainer

/// A routine ticks a `SessionLog` keyed by its title, the same way a session does — not by
/// the exercise ids `PlannedEvent.refs` carries for the Today list. Comparing a routine's
/// `refs` against `completed` (which holds titles) could never match, so a routine reminder
/// was never suppressed by its own tick. Pre-existing for morning mobility; it also reached
/// meditation, the cold plunge, and every day-pinned monthly recovery item.
final class ReminderSchedulerTests: XCTestCase {

    private func routine(id: String, title: String, exercises: [String]) -> DayPlanner.PlannedEvent {
        DayPlanner.PlannedEvent(
            id: id, kind: .routine, title: title, detail: "", time: .now,
            pinned: false, refs: exercises
        )
    }

    func testARoutineTickedByTitleIsSuppressedEvenThoughRefsAreExerciseIds() {
        let event = routine(
            id: "morning_mobility", title: "Morning Mobility",
            exercises: ["pulse_raiser", "cat_camel"]
        )
        XCTAssertTrue(
            ReminderScheduler.isFullyDone(event, completed: ["Morning Mobility"]),
            "the tick is a SessionLog titled 'Morning Mobility', not the exercise ids"
        )
    }

    func testARoutineIsNotSuppressedByAnUnrelatedCompletion() {
        let event = routine(id: "meditation", title: "Meditate 10 min", exercises: [])
        XCTAssertFalse(ReminderScheduler.isFullyDone(event, completed: ["Morning Mobility"]))
    }

    func testANoteOnlyRoutineWithEmptyRefsCanStillBeSuppressed() {
        // `!refs.isEmpty` in the general check would always fail a note-only routine, even
        // once it's ticked - the note-only case this bug also broke.
        let event = routine(id: "meditation", title: "Meditate 10 min", exercises: [])
        XCTAssertTrue(ReminderScheduler.isFullyDone(event, completed: ["Meditate 10 min"]))
    }

    func testASessionStillMatchesByItsRefsAsBefore() {
        let event = DayPlanner.PlannedEvent(
            id: "class-slot", kind: .session, title: "Lower A", detail: "", time: .now,
            pinned: false, refs: ["Lower A"]
        )
        XCTAssertTrue(ReminderScheduler.isFullyDone(event, completed: ["Lower A"]))
        XCTAssertFalse(ReminderScheduler.isFullyDone(event, completed: []))
    }
}
