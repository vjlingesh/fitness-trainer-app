import XCTest
@testable import FitnessTrainer

/// The planner is pure, so these tests hand it a day and read the clock back — no
/// container, no notifications, no ambient `Date()`.
final class DayPlannerTests: XCTestCase {

    private let day = DayPlannerTests.date(2026, 7, 29)       // a Wednesday

    // MARK: - Fixtures

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return Calendar.current.date(from: components)!
    }

    private func time(_ hhmm: String) -> Date { DayPlanner.clock(hhmm, on: day) }

    private func event(
        _ id: String,
        _ kind: String,
        anchor: String,
        offset: Int,
        ref: String = "",
        slot: String = "",
        earliest: String = "",
        latest: String = "",
        gap: Int = 0,
        avoidClass: Int = 0,
        title: String = "",
        exercises: [String] = [],
        days: [String] = [],
        optional: Bool = false,
        note: String = ""
    ) -> DayEvent {
        var out = DayEvent(
            id: id, kind: kind, anchor: anchor, offset: offset, ref: ref, slot: slot,
            title: title, exercises: exercises,
            earliest: earliest, latest: latest, gap: gap, avoidClass: avoidClass, note: note
        )
        out.days = days
        out.optional = optional
        return out
    }

    private func shape(_ events: [DayEvent]) -> DayShape {
        DayShape(wakeDefault: "07:00", bedTarget: "23:00", events: events)
    }

    /// The checked-in `plan.json`, read directly like `PlanDecodingTests` does, so a
    /// synthetic slot list can't mask what the real catalog actually decodes to.
    private func loadPlan() throws -> Plan {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
    }

    private func supplement(_ id: String, slot: String, frequency: String = "daily") -> Supplement {
        Supplement(
            id: id, name: id, dose: "1", timing: "", solubility: "water", withFood: false,
            frequency: frequency, perWeek: 0, daySlot: slot, rationale: "", owned: true, standby: false,
            evidence: "strong", sources: ["fixture"], provides: [:], product: "fixture",
            take: "1", cautions: []
        )
    }

    private func slot(_ title: String, kind: String, time: String, training: Bool) -> Slot {
        Slot(
            kind: kind, title: title, timeOfDay: "midday", time: time, detail: "",
            optional: false, muscles: [], exerciseIds: [], warmupIds: [], cooldownIds: [],
            creditsExposure: training, ref: ""
        )
    }

    private func meal(_ mealSlot: String) -> Meal {
        Meal(
            slot: mealSlot, name: mealSlot.capitalized, items: [], proteinG: 30, kcal: 500,
            nutrients: Nutrients(kcal: 500, protein: 30, carbs: 55, fat: 15, calciumMg: 150)
        )
    }

    private func planned(
        wake: Date?,
        events: [DayEvent],
        slots: [Slot] = [],
        meals: [Meal] = [],
        supplements: [Supplement] = [],
        takenAt: [String: Date] = [:],
        overrides: [String: Date] = [:]
    ) -> [DayPlanner.PlannedEvent] {
        DayPlanner.plan(
            date: day,
            wake: wake,
            shape: shape(events),
            slots: slots,
            meals: meals,
            supplements: supplements,
            takenAt: takenAt,
            overrides: overrides
        )
    }

    // MARK: - The daily morning block

    /// The offset is a medical constraint, not a preference: discs are at their most
    /// hydrated on waking, and the block must never be pulled back into that window.
    func testTheMorningRoutineWaitsAnHourAfterAnyWake() {
        let events = [
            event("morning_mobility", "routine", anchor: "wake", offset: 60,
                  title: "Morning Mobility", exercises: ["cat_camel", "shoulder_cars"])
        ]
        for wake in ["05:20", "07:00", "10:30"] {
            let out = planned(wake: time(wake), events: events)
            let routine = out.first { $0.kind == .routine }!
            XCTAssertEqual(
                routine.time, time(wake).addingTimeInterval(3600),
                "the block moved off the wake stamp for a \(wake) wake"
            )
            XCTAssertEqual(routine.refs, ["cat_camel", "shoulder_cars"])
        }
    }

    /// It isn't a slot, so an empty day must not make it disappear — that's the difference
    /// between this and the session event, and the reason it lives in the day shape.
    func testTheMorningRoutineStillRunsOnARestDay() {
        let events = [
            event("morning_mobility", "routine", anchor: "wake", offset: 60,
                  title: "Morning Mobility", exercises: ["cat_camel"])
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            slots: [slot("Rest + Recovery", kind: "rest", time: "", training: false)]
        )
        XCTAssertEqual(out.filter { $0.kind == .routine }.count, 1)
    }

    // MARK: - Reacting to when things were actually taken

    /// The morning stack taken an hour late must push the dose that has to stay clear of
    /// it, not leave the buffer measured against a time that didn't happen.
    func testALateMorningStackPushesTheDoseSpacedAgainstIt() {
        let events = [
            event("morning_supps", "supplement", anchor: "wake", offset: 50, slot: "morning"),
            event("afternoon_supps", "supplement", anchor: "wake", offset: 300,
                  slot: "afternoon", earliest: "10:00", latest: "17:00", gap: 120),
        ]
        let supplements = [
            supplement("multivitamin", slot: "morning"),
            supplement("fibre_supplement", slot: "afternoon"),
        ]
        // Planned 07:50; actually swallowed at 10:30.
        let out = planned(
            wake: time("07:00"),
            events: events,
            supplements: supplements,
            takenAt: ["multivitamin": time("10:30")]
        )
        let fiber = out.first { $0.refs.contains("fibre_supplement") }!
        XCTAssertGreaterThanOrEqual(
            fiber.time, time("12:30"),
            "the buffer should count from the 10:30 tick, not the 07:50 plan"
        )
    }

    func testATakenDoseKeepsTheTimeItWasActuallyTaken() {
        let events = [event("morning_supps", "supplement", anchor: "wake", offset: 50, slot: "morning")]
        let out = planned(
            wake: time("07:00"),
            events: events,
            supplements: [supplement("creatine", slot: "morning")],
            takenAt: ["creatine": time("10:30")]
        )
        let dose = out.first { $0.kind == .supplement }!
        XCTAssertEqual(dose.time, time("10:30"))
        XCTAssertTrue(dose.settled, "a dose already taken is history, not a proposal")
    }

    func testAPartlyTakenGroupStaysOnItsPlannedTime() {
        // One of two ticked: the row is still owed, so it keeps the planned time.
        let events = [event("morning_supps", "supplement", anchor: "wake", offset: 50, slot: "morning")]
        let out = planned(
            wake: time("07:00"),
            events: events,
            supplements: [supplement("creatine", slot: "morning"), supplement("d3", slot: "morning")],
            takenAt: ["creatine": time("10:30")]
        )
        let dose = out.first { $0.kind == .supplement }!
        XCTAssertEqual(dose.time, time("07:50"))
        XCTAssertFalse(dose.settled)
    }

    // MARK: - Anchoring

    func testMealsShiftWithAWakeStamp() {
        let events = [event("breakfast", "meal", anchor: "wake", offset: 45, ref: "breakfast")]
        let early = planned(wake: time("06:00"), events: events, meals: [meal("breakfast")])
        let late = planned(wake: time("10:00"), events: events, meals: [meal("breakfast")])

        XCTAssertEqual(early.first { $0.kind == .meal }?.time, time("06:45"))
        XCTAssertEqual(late.first { $0.kind == .meal }?.time, time("10:45"))
    }

    func testNoWakeStampFallsBackToTheCatalogDefault() {
        let events = [event("breakfast", "meal", anchor: "wake", offset: 45, ref: "breakfast")]
        let out = planned(wake: nil, events: events, meals: [meal("breakfast")])
        XCTAssertEqual(out.first { $0.kind == .meal }?.time, time("07:45"))
    }

    func testClampHoldsALateWakeInCheck() {
        let events = [
            event("breakfast", "meal", anchor: "wake", offset: 45, ref: "breakfast", latest: "10:30")
        ]
        // Wake + 45 would be 10:45; the cap pulls it back to 10:30, which is still after
        // the wake stamp so the floor doesn't come into it.
        let out = planned(wake: time("10:00"), events: events, meals: [meal("breakfast")])
        XCTAssertEqual(out.first { $0.kind == .meal }?.time, time("10:30"))
    }

    func testBookedClassDoesNotMove() {
        let classSlot = slot("Build - Glutes & Core", kind: "class", time: "13:40", training: true)
        let out = planned(wake: time("10:30"), events: [], slots: [classSlot])
        let session = out.first { $0.kind == .session }
        XCTAssertEqual(session?.time, time("13:40"))
        XCTAssertEqual(session?.pinned, true)
    }

    func testWorkoutSupplementsHangOffTheClassNotTheClock() {
        let classSlot = slot("Build", kind: "class", time: "13:40", training: true)
        let events = [event("pre", "supplement", anchor: "class", offset: -45, slot: "pre_workout")]
        let out = planned(
            wake: time("06:00"),
            events: events,
            slots: [classSlot],
            supplements: [supplement("glycine", slot: "pre_workout", frequency: "training_days")]
        )
        XCTAssertEqual(out.first { $0.kind == .supplement }?.time, time("12:55"))
    }

    func testClassAnchoredEventsDropWhenNothingIsBooked() {
        let events = [event("pre", "supplement", anchor: "class", offset: -45, slot: "pre_workout")]
        let out = planned(
            wake: time("07:00"),
            events: events,
            supplements: [supplement("glycine", slot: "pre_workout")]
        )
        XCTAssertFalse(out.contains { $0.kind == .supplement })
    }

    func testAFloatingTrainingSlotStillAnchorsTheWorkoutSupplements() {
        // The whole gym phase trains on floating slots. Requiring a pinned time here would
        // drop glycine, electrolytes and whey on every one of those days.
        let home = slot("Lower A - Posterior", kind: "strength", time: "", training: true)
        let events = [
            event("home_session", "session", anchor: "wake", offset: 120),
            event("pre", "supplement", anchor: "class", offset: -45, slot: "pre_workout")
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            slots: [home],
            supplements: [supplement("glycine", slot: "pre_workout", frequency: "training_days")]
        )
        XCTAssertEqual(out.first { $0.kind == .supplement }?.time, time("08:15"),
                       "pre-workout dose should sit 45 min before the 09:00 home session")
    }

    func testAPinnedClassWinsTheAnchorOverAFloatingSlot() {
        let home = slot("Zone-2 Cardio", kind: "cardio", time: "", training: false)
        let classSlot = slot("Build", kind: "class", time: "13:40", training: true)
        let events = [
            event("home_session", "session", anchor: "wake", offset: 120),
            event("pre", "supplement", anchor: "class", offset: -45, slot: "pre_workout")
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            slots: [home, classSlot],
            supplements: [supplement("glycine", slot: "pre_workout", frequency: "training_days")]
        )
        XCTAssertEqual(out.first { $0.kind == .supplement }?.time, time("12:55"))
    }

    func testAWakeStampFromAnotherDayIsProjectedOntoThisOne() {
        let events = [event("breakfast", "meal", anchor: "wake", offset: 45, ref: "breakfast")]
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: time("06:30"))!
        let out = planned(wake: yesterday, events: events, meals: [meal("breakfast")])
        XCTAssertEqual(out.first { $0.kind == .meal }?.time, time("07:15"))
    }

    func testFloatingSessionsRideTheWakeAnchor() {
        let home = slot("Home Strength", kind: "strength", time: "", training: true)
        let events = [event("home_session", "session", anchor: "wake", offset: 120)]
        let out = planned(wake: time("06:30"), events: events, slots: [home])
        let session = out.first { $0.kind == .session }
        XCTAssertEqual(session?.time, time("08:30"))
        XCTAssertEqual(session?.pinned, false)
    }

    func testNothingIsPlacedBeforeTheWakeStamp() {
        // The cap would otherwise drag breakfast to 10:30 for an 11:00 wake.
        let events = [
            event("breakfast", "meal", anchor: "wake", offset: 45, ref: "breakfast", latest: "10:30")
        ]
        let out = planned(wake: time("11:00"), events: events, meals: [meal("breakfast")])
        XCTAssertEqual(out.first { $0.kind == .meal }?.time, time("11:00"))
    }

    func testAMealMovesClearOfABookedClass() {
        // Thursday: lunch would land 12:30, ten minutes before a 12:40 circuit.
        let classSlot = slot("Build - Abs & Arms", kind: "class", time: "12:40", training: true)
        let events = [
            event("lunch", "meal", anchor: "wake", offset: 330, ref: "lunch", avoidClass: 60)
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            slots: [classSlot],
            meals: [meal("lunch")]
        )
        XCTAssertEqual(out.first { $0.kind == .meal }?.time, time("11:40"))
    }

    func testAMealAlreadyClearOfTheClassIsLeftAlone() {
        let classSlot = slot("Build", kind: "class", time: "17:40", training: true)
        let events = [
            event("lunch", "meal", anchor: "wake", offset: 330, ref: "lunch", avoidClass: 60)
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            slots: [classSlot],
            meals: [meal("lunch")]
        )
        XCTAssertEqual(out.first { $0.kind == .meal }?.time, time("12:30"))
    }

    // MARK: - Bedtime

    func testBedtimeIsTheSameWhateverTimeYouWoke() {
        // The whole point: a lie-in must not buy a later night.
        XCTAssertEqual(DayPlanner.bedtime(shape: shape([]), date: day), time("23:00"))

        for wake in ["05:30", "07:00", "08:30", "11:00"] {
            let events = [event("sleep", "sleep", anchor: "bed", offset: 0)]
            let out = planned(wake: time(wake), events: events)
            XCTAssertEqual(
                out.first { $0.kind == .sleep }?.time, time("23:00"),
                "a \(wake) wake moved bedtime"
            )
        }
    }

    func testALateWakeShortensTheNightRatherThanDelayingIt() {
        let events = [event("sleep", "sleep", anchor: "bed", offset: 0)]
        let late = planned(wake: time("09:00"), events: events)
        let bed = late.first { $0.kind == .sleep }!.time
        let hoursAwake = bed.timeIntervalSince(time("09:00")) / 3600
        XCTAssertEqual(hoursAwake, 14, accuracy: 0.01, "14 h awake, and an earlier start tomorrow")
    }

    // MARK: - Interactions

    func testFibreSupplementKeepsItsBufferFromOtherSupplements() {
        let events = [
            event("afternoon", "supplement", anchor: "wake", offset: 480, slot: "afternoon", gap: 60),
            event("morning", "supplement", anchor: "wake", offset: 450, slot: "morning")
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            supplements: [
                supplement("fibre_supplement", slot: "afternoon"),
                supplement("multivitamin", slot: "morning")
            ]
        )
        let fiber = out.first { $0.refs.contains("fibre_supplement") }!
        let other = out.first { $0.refs.contains("multivitamin") }!
        XCTAssertGreaterThanOrEqual(
            abs(fiber.time.timeIntervalSince(other.time)), 3600,
            "fiber must not land within an hour of another supplement"
        )
        XCTAssertGreaterThan(fiber.time, other.time, "the push should move it later, not earlier")
        XCTAssertEqual(other.time, time("14:30"), "the event without a gap shouldn't move")
    }

    /// The 08:30 wake that produced a 00:30 fibre_supplement dose. The evening is crowded — dinner
    /// supplements, magnesium, casein — so the only way to give the afternoon dose its two
    /// hours is to move it *earlier*, not to keep shoving it down the day.
    func testACrowdedEveningPushesTheFiberDoseEarlierNotPastBedtime() {
        let events = [
            event("morning_supps", "supplement", anchor: "wake", offset: 50, slot: "morning"),
            event("afternoon_supps", "supplement", anchor: "wake", offset: 540,
                  slot: "afternoon", earliest: "15:00", latest: "17:30", gap: 120),
            event("dinner_supps", "supplement", anchor: "bed", offset: -290, slot: "dinner"),
            event("bedtime_supps", "supplement", anchor: "bed", offset: -120, slot: "bedtime"),
            event("sleep", "sleep", anchor: "bed", offset: 0),
        ]
        let supplements = [
            supplement("multivitamin", slot: "morning"),
            supplement("fibre_supplement", slot: "afternoon"),
            supplement("curcumin", slot: "dinner"),
            supplement("magnesium", slot: "bedtime"),
        ]
        let out = planned(wake: time("08:30"), events: events, supplements: supplements)

        let fiber = out.first { $0.refs.contains("fibre_supplement") }!
        let bedtime = out.first { $0.kind == .sleep }!

        XCTAssertLessThan(fiber.time, bedtime.time, "fiber must not land after lights out")
        XCTAssertLessThanOrEqual(fiber.time, time("17:30"), "its own cap still applies")
        XCTAssertGreaterThanOrEqual(fiber.time, time("15:00"))
        for other in out where other.kind == .supplement && other.id != fiber.id {
            XCTAssertGreaterThanOrEqual(
                abs(fiber.time.timeIntervalSince(other.time)), 7200,
                "\(other.id) is inside the two-hour buffer"
            )
        }
    }

    /// A day with no room for the buffer at all: the optional dose steps aside rather than
    /// being taken at a time that defeats the point of taking it.
    func testAnAllOptionalEventIsSkippedWhenNoWindowFits() {
        let events = [
            event("afternoon_supps", "supplement", anchor: "wake", offset: 540,
                  slot: "afternoon", earliest: "16:00", latest: "16:30", gap: 120),
            event("dinner_supps", "supplement", anchor: "wake", offset: 570, slot: "dinner"),
            event("sleep", "sleep", anchor: "bed", offset: 0),
        ]
        let supplements = [
            supplement("fibre_supplement", slot: "afternoon", frequency: "as_needed"),
            supplement("curcumin", slot: "dinner"),
        ]
        let out = planned(wake: time("07:00"), events: events, supplements: supplements)

        let fiber = out.first { $0.refs.contains("fibre_supplement") }!
        XCTAssertTrue(fiber.deferred, "an as-needed dose with nowhere to go should stand down")
        XCTAssertFalse(fiber.deferredReason.isEmpty, "and should say why")
    }

    func testADailySupplementKeepsItsSlotEvenWhenCrowded() {
        // Same impossible day, but the dose is daily — the planner doesn't get to skip it.
        let events = [
            event("afternoon_supps", "supplement", anchor: "wake", offset: 540,
                  slot: "afternoon", earliest: "16:00", latest: "16:30", gap: 120),
            event("dinner_supps", "supplement", anchor: "wake", offset: 570, slot: "dinner"),
            event("sleep", "sleep", anchor: "bed", offset: 0),
        ]
        let supplements = [
            supplement("magnesium", slot: "afternoon"),
            supplement("curcumin", slot: "dinner"),
        ]
        let out = planned(wake: time("07:00"), events: events, supplements: supplements)

        let dose = out.first { $0.refs.contains("magnesium") }!
        XCTAssertFalse(dose.deferred, "a daily dose keeps its place; that call isn't the planner's")
    }

    func testNoSupplementIsEverScheduledAfterBedtime() {
        let events = [
            event("afternoon_supps", "supplement", anchor: "wake", offset: 540,
                  slot: "afternoon", earliest: "15:00", latest: "17:30", gap: 120),
            event("dinner_supps", "supplement", anchor: "bed", offset: -290, slot: "dinner"),
            event("casein", "supplement", anchor: "bed", offset: -60, ref: "casein"),
            event("bedtime_supps", "supplement", anchor: "bed", offset: -120, slot: "bedtime"),
            event("sleep", "sleep", anchor: "bed", offset: 0),
        ]
        let supplements = [
            supplement("fibre_supplement", slot: "afternoon"),
            supplement("curcumin", slot: "dinner"),
            supplement("casein", slot: "bedtime", frequency: "as_needed"),
            supplement("magnesium", slot: "bedtime"),
        ]
        // Walk a range of wake times, including the late ones that crowd the evening.
        for hour in [6, 7, 8, 9, 10] {
            let out = planned(
                wake: time(String(format: "%02d:30", hour)),
                events: events,
                supplements: supplements
            )
            let bedtime = out.first { $0.kind == .sleep }!
            for event in out where event.kind == .supplement {
                XCTAssertLessThanOrEqual(
                    event.time, bedtime.time,
                    "\(event.id) scheduled after bedtime on an \(hour):30 wake"
                )
            }
        }
    }

    func testTheBufferHoldsAgainstEverySupplementNotJustTheFirst() {
        // Enough colliding events to exhaust the old fixed move cap.
        var events = [event("fiber", "supplement", anchor: "wake", offset: 480, slot: "afternoon", gap: 60)]
        var supplements = [supplement("fibre_supplement", slot: "afternoon")]
        for index in 0..<9 {
            events.append(event("m\(index)", "supplement", anchor: "wake", offset: 480 + index * 20, slot: "s\(index)"))
            supplements.append(supplement("s\(index)", slot: "s\(index)"))
        }
        let out = planned(wake: time("07:00"), events: events, supplements: supplements)

        let fiber = out.first { $0.refs.contains("fibre_supplement") }!
        for other in out where other.kind == .supplement && other.id != fiber.id {
            XCTAssertGreaterThanOrEqual(
                abs(fiber.time.timeIntervalSince(other.time)), 3600,
                "\(other.id) is inside the fiber buffer"
            )
        }
    }

    func testASupplementNamedByRefIsNotAlsoListedByItsSlot() {
        let events = [
            event("casein", "supplement", anchor: "bed", offset: -60, ref: "casein"),
            event("bedtime", "supplement", anchor: "bed", offset: -45, slot: "bedtime")
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            supplements: [
                supplement("casein", slot: "bedtime", frequency: "as_needed"),
                supplement("magnesium", slot: "bedtime")
            ]
        )
        let caseinRows = out.filter { $0.refs.contains("casein") }
        XCTAssertEqual(caseinRows.count, 1)
        XCTAssertEqual(out.first { $0.id == "bedtime" }?.refs, ["magnesium"])
    }

    func testEventsComeBackInTimeOrder() {
        let events = [
            event("bedtime", "supplement", anchor: "bed", offset: -45, slot: "bedtime"),
            event("breakfast", "meal", anchor: "wake", offset: 45, ref: "breakfast")
        ]
        let out = planned(
            wake: time("07:00"),
            events: events,
            meals: [meal("breakfast")],
            supplements: [supplement("magnesium", slot: "bedtime")]
        )
        XCTAssertEqual(out, out.sorted { $0.time < $1.time })
        XCTAssertEqual(out.first?.kind, .wake, "the day starts with waking up")
    }

    // MARK: - The walk, the meditation and the plunge

    func testTheMiddayWalkLandsAfterLunch() {
        let events = [
            event("lunch", "meal", anchor: "wake", offset: 330, ref: "lunch"),
            event("midday_walk", "routine", anchor: "wake", offset: 390,
                  earliest: "12:00", latest: "15:00", title: "Midday Walk", exercises: ["daily_walk"])
        ]
        let out = planned(wake: time("07:00"), events: events, meals: [meal("lunch")])
        let walk = out.first { $0.id == "midday_walk" }!
        let lunch = out.first { $0.kind == .meal }!
        XCTAssertGreaterThan(walk.time, lunch.time, "the post-meal walk is the dose")
    }

    func testThePlungeOnlyAppearsOnItsOwnDays() throws {
        let events = [
            event("cold_plunge", "routine", anchor: "wake", offset: 90, latest: "11:00",
                  title: "Cold Plunge", days: ["Tue", "Thu"], optional: true)
        ]
        let monday = Self.date(2026, 7, 27)
        let tuesday = Self.date(2026, 7, 28)

        let mondayOut = DayPlanner.plan(
            date: monday, wake: DayPlanner.clock("07:00", on: monday), shape: shape(events),
            slots: [], meals: [], supplements: []
        )
        XCTAssertNil(mondayOut.first { $0.id == "cold_plunge" })

        let tuesdayOut = DayPlanner.plan(
            date: tuesday, wake: DayPlanner.clock("07:00", on: tuesday), shape: shape(events),
            slots: [], meals: [], supplements: []
        )
        let plunge = try XCTUnwrap(tuesdayOut.first { $0.id == "cold_plunge" })
        XCTAssertTrue(plunge.optional)
    }

    func testThePlungeStandsDownWhenTheDayHoldsStrength() {
        let events = [
            event("cold_plunge", "routine", anchor: "wake", offset: 90, latest: "11:00",
                  title: "Cold Plunge", days: ["Tue", "Thu"], optional: true)
        ]
        let tuesday = Self.date(2026, 7, 28)
        let lift = slot("Swapped lift", kind: "strength", time: "", training: true)

        let out = DayPlanner.plan(
            date: tuesday, wake: DayPlanner.clock("07:00", on: tuesday), shape: shape(events),
            slots: [lift], meals: [], supplements: []
        )
        XCTAssertNil(
            out.first { $0.id == "cold_plunge" },
            "cold within 4-6 h after strength blunts the growth signal"
        )
    }

    func testMeditationIsPlacedEvenThoughItNamesNoExercise() {
        let events = [
            event("meditation", "routine", anchor: "wake", offset: 75,
                  title: "Meditate 10 min", note: "Breath-focused is fine.")
        ]
        let out = planned(wake: time("07:00"), events: events)
        let sit = out.first { $0.id == "meditation" }!
        XCTAssertTrue(sit.refs.isEmpty)
        XCTAssertFalse(sit.detail.isEmpty)
    }

    // MARK: - The periodic layer

    /// `PlanDates.weekOfMonth` counts Sunday-first calendar weeks (`Calendar.current` here
    /// has `firstWeekday == 1`), so August 2026's second week is Aug 2-8 and an event pinned
    /// to week 2 / Sun lands on Aug 2 — not Aug 9, which is actually the *third* Sunday-first
    /// week.
    func testWeekOfMonthCountsSundayFirstWeeks() {
        XCTAssertEqual(PlanDates.weekOfMonth(Self.date(2026, 8, 2)), 2)
        XCTAssertEqual(PlanDates.weekOfMonth(Self.date(2026, 8, 9)), 3)
        XCTAssertEqual(PlanDates.weekOfMonth(Self.date(2026, 8, 3)), 2)
    }

    /// Sauna has a count and no day: it's a commitment with no date, and putting it on an
    /// arbitrary day would be inventing one. It belongs on the More tab.
    func testAnUnpinnedMonthlyItemIsNotPlacedOnTheTimeline() throws {
        let plan = try loadPlan()
        let anyDay = Self.date(2026, 8, 2)
        let out = DayPlanner.plan(
            date: anyDay, wake: DayPlanner.clock("07:00", on: anyDay), shape: shape([]),
            slots: [], meals: [], supplements: [],
            monthly: plan.monthly, recovery: plan.recovery
        )
        XCTAssertNil(out.first { $0.id == "monthly.sauna" })
    }

    // MARK: - Overrides

    func testAnOverridePlacesTheEventAtThatTime() {
        let events = [event("dinner", "meal", anchor: "wake", offset: 600, ref: "dinner", latest: "20:30")]
        let moved = time("20:00")
        let out = planned(
            wake: time("07:00"), events: events, meals: [meal("dinner")], overrides: ["dinner": moved]
        )
        let dinner = out.first { $0.id == "dinner" }!
        XCTAssertEqual(dinner.time, moved)
        XCTAssertTrue(dinner.moved)
    }

    /// Dinner carries `latest: "20:30"`. An explicit 21:00 is an instruction, not a
    /// proposal the clamp gets to overrule.
    func testAnOverrideBeatsTheEventsOwnLatestCap() {
        let events = [event("dinner", "meal", anchor: "wake", offset: 600, ref: "dinner", latest: "20:30")]
        let late = time("21:00")
        let out = planned(
            wake: time("07:00"), events: events, meals: [meal("dinner")], overrides: ["dinner": late]
        )
        XCTAssertEqual(out.first { $0.id == "dinner" }?.time, late)
    }

    /// The afternoon fiber dose declares `gap: 120`. Pin it near the morning stack — close
    /// enough that `separate` would ordinarily relocate it to hold the gap — and it must
    /// stay exactly where it was placed, the way a settled dose does.
    func testAMovedEventIsNotReSpacedBySeparate() {
        let events = [
            event("morning_supps", "supplement", anchor: "wake", offset: 50, slot: "morning"),
            event("afternoon_supps", "supplement", anchor: "wake", offset: 300,
                  slot: "afternoon", earliest: "10:00", latest: "17:00", gap: 120),
        ]
        let supplements = [
            supplement("multivitamin", slot: "morning"),
            supplement("fibre_supplement", slot: "afternoon"),
        ]
        let pinned = time("08:30")
        let out = planned(
            wake: time("07:00"), events: events, supplements: supplements,
            overrides: ["afternoon_supps": pinned]
        )
        let dose = out.first { $0.id == "afternoon_supps" }!
        XCTAssertEqual(dose.time, pinned)
        XCTAssertTrue(dose.moved)
    }

    func testAnOverrideStillCannotLandBeforeWaking() {
        let events = [event("lunch", "meal", anchor: "wake", offset: 330, ref: "lunch")]
        let tooEarly = time("04:00")
        let out = planned(
            wake: time("07:00"), events: events, meals: [meal("lunch")], overrides: ["lunch": tooEarly]
        )
        XCTAssertGreaterThanOrEqual(out.first { $0.id == "lunch" }!.time, time("07:00"))
    }

    func testNoOverridesChangesNothing() {
        let events = [event("lunch", "meal", anchor: "wake", offset: 330, ref: "lunch")]
        let out = planned(wake: time("07:00"), events: events, meals: [meal("lunch")])
        XCTAssertFalse(out.contains { $0.moved })
    }

    /// `avoidClass` runs after placement and is unconditional today; an override must not
    /// be quietly overruled by it, or `moved: true` would be reported next to a time the
    /// user never chose.
    func testAnOverrideIsNotPulledEarlierByAvoidClass() {
        let classSlot = slot("Build - Abs & Arms", kind: "class", time: "12:00", training: true)
        let events = [
            event("lunch", "meal", anchor: "wake", offset: 330, ref: "lunch", avoidClass: 60)
        ]
        let moved = time("11:45")
        let out = planned(
            wake: time("07:00"), events: events, slots: [classSlot], meals: [meal("lunch")],
            overrides: ["lunch": moved]
        )
        let lunch = out.first { $0.id == "lunch" }!
        XCTAssertEqual(lunch.time, moved)
        XCTAssertTrue(lunch.moved)
    }

    /// `morning_mobility` carries no `latest:` cap on purpose — a cap is exactly what would
    /// let a late wake pull the block back under the hour discs need to rehydrate. An
    /// override bypasses `clamp` entirely, so it needs its own floor at wake+offset. Later
    /// is safe and stays honoured; earlier is not.
    func testAnOverrideCannotPullMorningMobilityUnderItsFloor() {
        let events = [
            event("morning_mobility", "routine", anchor: "wake", offset: 60,
                  title: "Morning Mobility", exercises: ["cat_camel"])
        ]
        let tooEarly = time("07:20")
        let tooEarlyOut = planned(
            wake: time("07:00"), events: events, overrides: ["morning_mobility": tooEarly]
        )
        XCTAssertEqual(
            tooEarlyOut.first { $0.id == "morning_mobility" }?.time, time("08:00"),
            "an override under wake+60 must be floored, not honoured"
        )

        let later = time("09:00")
        let laterOut = planned(
            wake: time("07:00"), events: events, overrides: ["morning_mobility": later]
        )
        XCTAssertEqual(
            laterOut.first { $0.id == "morning_mobility" }?.time, later,
            "a later override is safe and should be honoured"
        )
    }

    /// The cascade's other direction: a movable, gap-declaring neighbour must still
    /// reposition itself around a moved anchor, not just leave the moved event alone.
    func testAGapDeclaringNeighbourStillRepositionsAroundAMovedEvent() {
        let events = [
            event("morning_supps", "supplement", anchor: "wake", offset: 50,
                  slot: "morning", earliest: "06:00", latest: "12:00", gap: 120),
            event("afternoon_supps", "supplement", anchor: "wake", offset: 300, slot: "afternoon"),
        ]
        let supplements = [
            supplement("multivitamin", slot: "morning"),
            supplement("fibre_supplement", slot: "afternoon"),
        ]
        let moved = time("08:30")
        let out = planned(
            wake: time("07:00"), events: events, supplements: supplements,
            overrides: ["afternoon_supps": moved]
        )
        let multivitamin = out.first { $0.id == "morning_supps" }!
        let fibreSupplement = out.first { $0.id == "afternoon_supps" }!
        XCTAssertEqual(fibreSupplement.time, moved, "the moved event itself does not budge")
        XCTAssertGreaterThanOrEqual(
            abs(multivitamin.time.timeIntervalSince(fibreSupplement.time)), 7200,
            "the gap-declaring neighbour should have repositioned around the moved anchor"
        )
    }
}
