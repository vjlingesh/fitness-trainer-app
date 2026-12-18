import Foundation
import XCTest
@testable import FitnessTrainer

/// `CoachView.sessionDone` used to be built from the whole `sessionLogs` query rather than
/// the day's own slice, so a class with the same title marked done on *any* day satisfied
/// today's lookup. That's load-bearing for one case: a day whose only planned slot is
/// mobility, where `WeekView.isDayDone` is false by design and the title-match fallback is
/// what has to carry it.
final class CoachViewTests: XCTestCase {

    private func mobilitySlot() -> Slot {
        Slot(
            kind: "mobility", title: "Morning Mobility", timeOfDay: "AM", time: "",
            detail: "", optional: false, muscles: [], exerciseIds: [],
            warmupIds: [], cooldownIds: [], creditsExposure: false, ref: ""
        )
    }

    func testAMobilityOnlyDayReadsAsDoneWhenTodaysLogIsTicked() {
        let slot = mobilitySlot()
        let today = SessionLog(
            date: .now, slotTitle: slot.title, kind: "mobility", muscles: [], done: true
        )
        XCTAssertTrue(
            CoachView.sessionDone(slots: [slot], dayLogs: [today]),
            "isDayDone excludes mobility, so the title-match fallback must catch it"
        )
    }

    func testAMobilityOnlyDayIsNotDoneWithoutTodaysOwnLog() {
        // The regression: a same-titled log from another day must not leak in. Callers are
        // responsible for filtering to today before calling this, which is what dayLogs
        // being empty here stands in for.
        let slot = mobilitySlot()
        XCTAssertFalse(CoachView.sessionDone(slots: [slot], dayLogs: []))
    }

    func testATrainingSlotStillUsesIsDayDoneRatherThanTitleMatch() {
        let slot = Slot(
            kind: "strength", title: "Lower A", timeOfDay: "AM", time: "",
            detail: "", optional: false, muscles: ["glutes"], exerciseIds: ["squat"],
            warmupIds: [], cooldownIds: [], creditsExposure: true, ref: ""
        )
        let today = SessionLog(
            date: .now, slotTitle: slot.title, kind: "strength", muscles: ["glutes"], done: true
        )
        XCTAssertTrue(CoachView.sessionDone(slots: [slot], dayLogs: [today]))
    }
}
