import SwiftData
import XCTest
@testable import FitnessTrainer

final class CustomExerciseTests: XCTestCase {

    @MainActor
    private func makeContainer() -> ModelContainer {
        // swiftlint:disable:next force_try - in a test a throw here should fail loudly, not be handled
        try! ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    @MainActor
    func testCustomExerciseRoundTripsThroughTheStore() {
        let container = makeContainer()
        let context = container.mainContext
        let exercise = CustomExercise(id: "custom_face_pulls_2", name: "Face Pulls 2", muscles: ["rear_delts"])
        context.insert(exercise)
        try? context.save()

        let fetched = try? context.fetch(FetchDescriptor<CustomExercise>())
        XCTAssertEqual(fetched?.first?.id, "custom_face_pulls_2")
        XCTAssertEqual(fetched?.first?.muscles, ["rear_delts"])
    }

    func testSlugIsStableAndPrefixed() {
        XCTAssertEqual(CustomExercise.slug(for: "Calf Raises!"), "custom_calf_raises")
        XCTAssertEqual(CustomExercise.slug(for: "  Forearm  Curl  "), "custom_forearm_curl")
        XCTAssertEqual(CustomExercise.slug(for: "Calf Raises!"), CustomExercise.slug(for: "Calf Raises!"),
                        "same name must always slug to the same id, so re-adding it reuses the row")
    }

    func testAsExerciseCarriesTheTypedMuscles() {
        let custom = CustomExercise(id: "custom_forearm_curl", name: "Forearm Curl", muscles: ["grip"])
        let exercise = custom.asExercise
        XCTAssertEqual(exercise.id, "custom_forearm_curl")
        XCTAssertEqual(exercise.name, "Forearm Curl")
        XCTAssertEqual(exercise.muscles, ["grip"])
        XCTAssertEqual(exercise.pattern, "extra")
    }

    @MainActor
    func testPinnedExerciseKeyIsSlotAndExerciseTogether() {
        let container = makeContainer()
        let context = container.mainContext
        let pin = PinnedExercise(slotTitle: "Push Day", exerciseID: "calf_raise", exerciseName: "KOT Calf Raise")
        context.insert(pin)
        try? context.save()

        XCTAssertEqual(pin.key, "Push Day|calf_raise")
        let fetched = try? context.fetch(FetchDescriptor<PinnedExercise>())
        XCTAssertEqual(fetched?.count, 1)
    }

    // MARK: - LogStore helpers

    @MainActor
    func testAddCustomExerciseReusesTheSameRowForTheSameName() {
        let container = makeContainer()
        let context = container.mainContext

        let first = LogStore.addCustomExercise(name: "Forearm Curl", muscles: ["grip"], in: context)
        let second = LogStore.addCustomExercise(name: "Forearm Curl", muscles: ["grip"], in: context)

        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(LogStore.customExercises(in: context).count, 1,
                        "adding the same name twice must not fork into two rows")
    }

    @MainActor
    func testPinThenUnpinRoundTrips() {
        let container = makeContainer()
        let context = container.mainContext

        LogStore.pin(exerciseID: "calf_raise", exerciseName: "KOT Calf Raise", toSlot: "Push Day", in: context)
        XCTAssertEqual(LogStore.pinnedExercises(in: context).count, 1)

        LogStore.pin(exerciseID: "calf_raise", exerciseName: "KOT Calf Raise", toSlot: "Push Day", in: context)
        XCTAssertEqual(LogStore.pinnedExercises(in: context).count, 1, "pinning twice must not duplicate")

        LogStore.unpin(exerciseID: "calf_raise", fromSlot: "Push Day", in: context)
        XCTAssertTrue(LogStore.pinnedExercises(in: context).isEmpty)
    }

    @MainActor
    func testPinIsScopedToItsOwnSlotTitle() {
        let container = makeContainer()
        let context = container.mainContext

        LogStore.pin(exerciseID: "calf_raise", exerciseName: "KOT Calf Raise", toSlot: "Push Day", in: context)
        LogStore.pin(exerciseID: "calf_raise", exerciseName: "KOT Calf Raise", toSlot: "Pull Day", in: context)

        XCTAssertEqual(LogStore.pinnedExercises(in: context).count, 2,
                        "the same exercise pinned to two different slots is two rows")
    }

    // MARK: - SessionResolver extension

    private func exercise(_ id: String, muscles: [String]) -> Exercise {
        Exercise(
            id: id, name: id, muscles: muscles, pattern: "pull",
            gym: "gym", home: "home", prehabFor: [], homeEquipment: [], notes: ""
        )
    }

    @MainActor
    func testLoadHistoryCreditsACustomExercisesMuscles() {
        let session = SessionLog(
            date: .now, slotTitle: "Push Day", kind: "strength", muscles: [], done: true
        )
        let custom = CustomExercise(id: "custom_forearm_curl", name: "Forearm Curl", muscles: ["grip"])
        let sets = [SetLog(
            sessionID: session.id, exerciseID: "custom_forearm_curl", exerciseName: "Forearm Curl",
            setIndex: 1, weight: 15, reps: 12, date: .now
        )]

        let records = SessionResolver.loadHistory(
            from: [session], sets: sets, exercises: [:], customExercises: [custom],
            since: Date.now.addingTimeInterval(-86_400)
        )

        XCTAssertEqual(records.first?.muscles, ["grip"],
                        "a custom exercise's muscles must reach the heatmap the same as a catalog one")
    }

    @MainActor
    func testLoadHistoryWithNoCustomExercisesBehavesAsBefore() {
        let session = SessionLog(
            date: .now, slotTitle: "Upper", kind: "strength", muscles: ["chest"], done: true
        )
        let records = SessionResolver.loadHistory(
            from: [session], sets: [], exercises: [:],
            since: Date.now.addingTimeInterval(-86_400)
        )
        XCTAssertEqual(records.first?.muscles, ["chest"], "default empty customExercises changes nothing")
    }

    @MainActor
    func testExtraExercisesReturnsPinnedThenSessionOnlyExtras() {
        let sessionID = UUID()
        let catalog: [String: Exercise] = [
            "chest_supported_row": exercise("chest_supported_row", muscles: ["lats"]),
            "calf_raise": exercise("calf_raise", muscles: ["calves"]),
        ]
        let custom = CustomExercise(id: "custom_forearm_curl", name: "Forearm Curl", muscles: ["grip"])
        let planned = [catalog["chest_supported_row"]!]
        let pins = [PinnedExercise(slotTitle: "Push Day", exerciseID: "calf_raise", exerciseName: "KOT Calf Raise")]
        let sets = [
            SetLog(sessionID: sessionID, exerciseID: "custom_forearm_curl", exerciseName: "Forearm Curl",
                   setIndex: 1, weight: 15, reps: 12, date: .now),
        ]

        let extras = SessionResolver.extraExercises(
            slotTitle: "Push Day", sessionID: sessionID, planned: planned, exercises: catalog,
            customExercises: [custom], pins: pins, setLogs: sets
        )

        XCTAssertEqual(extras.map(\.id), ["calf_raise", "custom_forearm_curl"],
                        "pinned exercises come first, then this session's unpinned extras")
    }

    @MainActor
    func testExtraExercisesExcludesWhatsAlreadyPlanned() {
        let sessionID = UUID()
        let catalog: [String: Exercise] = ["calf_raise": exercise("calf_raise", muscles: ["calves"])]
        let planned = [catalog["calf_raise"]!]
        let pins = [PinnedExercise(slotTitle: "Push Day", exerciseID: "calf_raise", exerciseName: "KOT Calf Raise")]

        let extras = SessionResolver.extraExercises(
            slotTitle: "Push Day", sessionID: sessionID, planned: planned, exercises: catalog,
            customExercises: [], pins: pins, setLogs: []
        )

        XCTAssertTrue(extras.isEmpty, "already-planned exercises must not show up twice")
    }

    @MainActor
    func testExtraExercisesIgnoresPinsForOtherSlots() {
        let sessionID = UUID()
        let catalog: [String: Exercise] = ["calf_raise": exercise("calf_raise", muscles: ["calves"])]
        let pins = [PinnedExercise(slotTitle: "Pull Day", exerciseID: "calf_raise", exerciseName: "KOT Calf Raise")]

        let extras = SessionResolver.extraExercises(
            slotTitle: "Push Day", sessionID: sessionID, planned: [], exercises: catalog,
            customExercises: [], pins: pins, setLogs: []
        )

        XCTAssertTrue(extras.isEmpty, "a pin for a different slot title must not leak in")
    }

    // MARK: - The call sites

    /// Found by the FT-019 parity scan, which flagged the droid twin of this and left the ios
    /// side open. It is the same defect: `WorkoutView` held `customExercises` and passed it to
    /// `effectiveSlots` and `extraExercises` while omitting it from `session` and `daySignals`,
    /// so the recovery debt the engine scored against and the debt the `muscle_hot` advisory
    /// read both excluded hand-typed work — while `BodyView`, which passes it, included it.
    /// Two screens disagreeing about the same muscle on the same morning.
    ///
    /// `SessionResolver` states the intent directly at the `recovery:` argument it feeds the
    /// engine: computing the debt twice "invites the two answers to drift". An omitted
    /// defaulted argument is the same drift arriving by a quieter route.
    ///
    /// This reads the source because the defect lives in a SwiftUI view's computed property,
    /// which no unit test can reach — the same reasoning as `DesignSystemTests`. Crude, and it
    /// is the only thing that catches the next omission.
    func testWorkoutViewPassesCustomExercisesToEveryResolverCallThatTakesThem() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Views/WorkoutView.swift")
        let text = try String(contentsOf: url, encoding: .utf8)

        // The window is the call's own argument list, found by matching the parenthesis it
        // opens. An earlier version of this test bounded the window by scanning for the next
        // closing brace instead, which overran into the *following* call — one that does pass
        // the argument — so the guard passed against the very defect it exists to catch.
        // Mutation-checked: removing `customExercises:` from any of these four fails this.
        let calls = ["session", "daySignals", "recoveryDebt", "extraExercises"]
        for name in calls {
            guard let start = text.range(of: "SessionResolver.\(name)(") else {
                XCTFail("WorkoutView no longer calls SessionResolver.\(name) — update this test")
                continue
            }
            var depth = 1
            var index = start.upperBound
            while index < text.endIndex, depth > 0 {
                if text[index] == "(" { depth += 1 }
                if text[index] == ")" { depth -= 1 }
                if depth > 0 { index = text.index(after: index) }
            }
            XCTAssertEqual(depth, 0, "unbalanced parentheses after SessionResolver.\(name)")
            let window = String(text[start.upperBound..<index])
            XCTAssertTrue(
                window.contains("customExercises:"),
                "WorkoutView.\(name) drops customExercises — hand-typed sets vanish from the "
                    + "debt this screen reasons over, while BodyView still counts them"
            )
        }
    }
}
