import XCTest
@testable import FitnessTrainer

/// Guards the contract between `plan export` in the Python repo and the app.
final class PlanDecodingTests: XCTestCase {

    private func loadPlan() throws -> Plan {
        // Read the checked-in file directly, so a stale copy inside a built app bundle
        // can't mask a schema change.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
    }

    func testPlanDecodes() throws {
        let plan = try loadPlan()
        XCTAssertEqual(plan.schemaVersion, 15)
        XCTAssertFalse(plan.phases.isEmpty)
        XCTAssertFalse(plan.exercises.isEmpty)
        XCTAssertFalse(plan.supplements.isEmpty)
        XCTAssertFalse(plan.body.groups.isEmpty)
        XCTAssertFalse(plan.dayShape.events.isEmpty)
    }

    /// The ladder half of schemaVersion 7, checked against the real exported plan rather than
    /// a fixture — the three rules below are the ones a catalog edit can silently break, and
    /// each would fail as a no-op at runtime rather than as an error.
    func testTheAuthoredLaddersDecodeAndResolve() throws {
        let plan = try loadPlan()
        let known = Set(plan.exercises.map(\.id))
        let patterns = plan.progressionPatternsByID

        XCTAssertFalse(patterns.isEmpty, "progression_patterns.yaml must reach the app")

        let anchors = plan.exercises.filter { !$0.ladder.isEmpty }
        XCTAssertFalse(anchors.isEmpty, "at least one ladder is authored")

        for anchor in anchors {
            XCTAssertTrue(
                anchor.ladder.contains(anchor.id),
                "\(anchor.id) is not a rung of its own ladder, so it has no starting rung"
            )
            XCTAssertTrue(
                Set(anchor.ladder).isSubset(of: known),
                "\(anchor.id)'s ladder names an exercise that doesn't exist"
            )
            XCTAssertNotNil(
                patterns[anchor.progressionPattern],
                "\(anchor.id) points at progression pattern '\(anchor.progressionPattern)', which is absent"
            )
        }
    }

    /// Only the anchor carries a ladder. Two stateful entries in one ladder disagree about
    /// which rung is current and it never advances — a set is logged against the substituted
    /// rung, not the anchor.
    func testOnlyTheAnchorDeclaresALadder() throws {
        let plan = try loadPlan()
        let byID = plan.exercisesByID
        for anchor in plan.exercises where !anchor.ladder.isEmpty {
            for rung in anchor.ladder where rung != anchor.id {
                XCTAssertTrue(
                    byID[rung]?.ladder.isEmpty ?? true,
                    "\(rung) is a rung of \(anchor.id) and must not declare a ladder of its own"
                )
            }
        }
    }

    func testEveryPhaseHasSevenDaysAndAStartDate() throws {
        for phase in try loadPlan().phases {
            XCTAssertEqual(phase.week.count, 7, "\(phase.id) is not a full week")
            XCTAssertFalse(phase.startsOn.isEmpty, "\(phase.id) has no start date")
            XCTAssertFalse(phase.muscleTargets.isEmpty, "\(phase.id) has no muscle targets")
        }
    }

    func testSlotExerciseIdsResolve() throws {
        let plan = try loadPlan()
        let known = Set(plan.exercises.map(\.id))
        for phase in plan.phases {
            for day in phase.week {
                for slot in day.slots {
                    XCTAssertTrue(
                        Set(slot.exerciseIds).isSubset(of: known),
                        "\(slot.title) references unknown exercises"
                    )
                }
            }
        }
    }

    func testWarmupAndCooldownIdsResolve() throws {
        let plan = try loadPlan()
        let known = Set(plan.exercises.map(\.id))
        for phase in plan.phases {
            for day in phase.week {
                for slot in day.slots {
                    let prep = Set(slot.warmupIds).union(slot.cooldownIds)
                    XCTAssertTrue(prep.isSubset(of: known), "\(slot.title) has unknown prep drills")
                    // Prep is not work. Overlapping ids would double-list a movement in the
                    // session and, worse, imply the warm-up counts toward the sets.
                    XCTAssertTrue(prep.isDisjoint(with: Set(slot.exerciseIds)), slot.title)
                }
            }
        }
    }

    func testTheMorningMobilityBlockDecodesWithItsDrills() throws {
        // Scoped to this one event, not every `kind: routine` - meditation and cold_plunge
        // are routines too, and they carry a note instead of exercise ids on purpose.
        let plan = try loadPlan()
        let known = Set(plan.exercises.map(\.id))
        let routine = plan.dayShape.events.first { $0.id == "morning_mobility" }
        XCTAssertNotNil(routine, "the morning mobility block is gone")
        XCTAssertFalse(routine!.title.isEmpty)
        XCTAssertFalse(routine!.exercises.isEmpty)
        XCTAssertTrue(Set(routine!.exercises).isSubset(of: known))
    }

    func testEveryTrainedMuscleIsOnTheBodyMap() throws {
        let plan = try loadPlan()
        let mapped = Set(plan.body.groups.flatMap(\.members)).union(plan.body.ignore)
        let used = Set(plan.exercises.flatMap(\.muscles))
            .union(plan.phases.flatMap { $0.week.flatMap { $0.slots.flatMap(\.muscles) } })
        XCTAssertTrue(used.isSubset(of: mapped), "unmapped muscles: \(used.subtracting(mapped).sorted())")
    }

    func testEveryBodyGroupHasAShapeToDrawIt() throws {
        let plan = try loadPlan()
        let drawn = Set((BodyLayout.front + BodyLayout.back).map(\.id))
        let declared = Set(plan.body.groups.map(\.id))
        XCTAssertTrue(declared.isSubset(of: drawn), "groups with no shape: \(declared.subtracting(drawn).sorted())")
        XCTAssertTrue(drawn.isSubset(of: declared), "shapes with no group: \(drawn.subtracting(declared).sorted())")
    }

    func testNutritionCoversEveryDay() throws {
        let plan = try loadPlan()
        for day in ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"] {
            XCTAssertFalse((plan.nutrition.week[day] ?? []).isEmpty, "no meals for \(day)")
        }
    }

    func testEveryExerciseDeclaresHomeEquipment() throws {
        let plan = try loadPlan()
        XCTAssertFalse(plan.equipment.isEmpty)
        let owned = Set(plan.equipment.map(\.id))
        for exercise in plan.exercises {
            // A movement with no home variant at all declares no kit for one, and only
            // `plannable: false` entries may be in that state — the general gym work, which
            // can never be in a session and so can never block one. The exporter enforces
            // that pairing; here it is enough to skip them.
            if !exercise.home.isEmpty {
                XCTAssertFalse(
                    exercise.homeEquipment.isEmpty,
                    "\(exercise.id) declares no home equipment"
                )
            }
            for kit in exercise.homeEquipment {
                XCTAssertTrue(owned.contains(kit), "\(exercise.id) needs unowned \(kit)")
            }
        }
    }

    /// `TodayView.toggleDone(_:session:)` reads a floating session slot's anchor via
    /// `Plan.floatingSessionIsWakeAnchored` rather than `Plan.isWakeAnchored(eventID:)`,
    /// because a `Slot` carries no `DayEvent` id of its own to look up - `DayPlanner` gives
    /// it a synthetic `"session.<slot.id>"` id instead of `home_session`'s real one. That
    /// makes the two mechanisms genuinely necessary rather than a stray duplicate, so this
    /// pins the fact `floatingSessionIsWakeAnchored` depends on: `day.yaml` still has
    /// exactly one `session`-kind event and it's still anchored to wake. A future edit that
    /// moved it to `bed` or `class` should fail loudly here rather than silently changing
    /// what a home-session tick implies about the wake stamp.
    func testHomeSessionIsWakeAnchored() throws {
        let plan = try loadPlan()
        let sessionEvents = plan.dayShape.events.filter { $0.kind == "session" }
        XCTAssertEqual(sessionEvents.count, 1, "floatingSessionIsWakeAnchored assumes exactly one")
        XCTAssertEqual(sessionEvents.first?.id, "home_session")
        XCTAssertEqual(sessionEvents.first?.anchor, "wake")
    }

    /// Also pins the fixture shape itself: a key absent from the JSON is a decode failure even
    /// where the property has a default, which is why the exporter writes every advisory key.
    func testExerciseDecodesAdvisories() throws {
        let json = """
        {"id":"ohp","name":"Overhead press","muscles":["front_delts"],"pattern":"push",
         "group":"push","plannable":true,"caution":"","gym":"Barbell","home":"Band",
         "prehabFor":[],"homeEquipment":[],"notes":"","loadGym":"weight","loadHome":"band",
         "progressionPattern":"","ladder":[],
         "advisories":[{"when":"muscle_hot","threshold":0.6,"severity":"mild","withinDays":7,
                        "phases":[],"say":"Shoulders still owe recovery."}]}
        """
        let data = Data(json.utf8)
        let exercise = try JSONDecoder().decode(Exercise.self, from: data)
        XCTAssertEqual(exercise.advisories.count, 1)
        XCTAssertEqual(exercise.advisories[0].when, "muscle_hot")
        XCTAssertEqual(exercise.advisories[0].threshold, 0.6, accuracy: 0.0001)
        XCTAssertEqual(exercise.advisories[0].say, "Shoulders still owe recovery.")
    }

    /// The exported plan carries the key on every exercise, so an advisory authored later
    /// cannot fail to decode on a build that shipped before it.
    func testEveryExportedExerciseCarriesAnAdvisoryList() throws {
        let plan = try loadPlan()
        XCTAssertFalse(plan.exercises.isEmpty)
        for exercise in plan.exercises {
            XCTAssertTrue(exercise.advisories.allSatisfy { !$0.say.isEmpty })
        }
    }
}
