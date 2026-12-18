import SwiftData
import XCTest
@testable import FitnessTrainer

/// `MealLog`, the schema it arrived in, and what the export does with it.
///
/// Two things here are load-bearing beyond the obvious. The schema has to name the new
/// models or the store won't open under it — and the logs are the only copy. And the export
/// has to carry the pair of numbers without carrying the key.
@MainActor
final class MealLogTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        // Built through the versioned schema rather than a hand-listed set of models, so a
        // model added to `MealLog`'s version and forgotten here fails as a test rather than
        // as a store that won't open on the phone.
        container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() {
        container = nil
    }

    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: .now)!
    }

    @discardableResult
    private func log(
        slot: String = "dinner", kcal: Int = 600, protein: Int = 30,
        note: String = "", edited: Bool = false, on date: Date = .now
    ) -> MealLog {
        let row = MealLog(
            dayKey: PlanDates.isoDay.string(from: date),
            date: date,
            slot: slot,
            note: note,
            kcal: kcal,
            proteinG: protein,
            calciumMg: 200,
            source: "ai",
            edited: edited
        )
        context.insert(row)
        try? context.save()
        return row
    }

    /// Every meal row, the way the screen holds them: the repeat ranking takes an array
    /// rather than a context, because it is read on every render.
    private func allMeals() -> [MealLog] {
        (try? context.fetch(FetchDescriptor<MealLog>())) ?? []
    }

    private func supplement(_ id: String, provides: [String: Double]) -> Supplement {
        Supplement(
            id: id, name: id, dose: "", timing: "", solubility: "n/a", withFood: false,
            frequency: "daily", perWeek: 0, daySlot: "morning", rationale: "", owned: true,
            standby: false, evidence: "moderate", sources: [], provides: provides,
            product: "", take: "", cautions: []
        )
    }

    // MARK: - Schema

    /// The entity name, which is what the store keys on. `SchemaV1.SetLog` and the live
    /// `SetLog` are two Swift types describing one entity, so the tests about *coverage* have
    /// to compare unqualified names. The checksum test below deliberately does the opposite.
    private func entityNames(_ version: any VersionedSchema.Type) -> [String] {
        version.models.map { String(describing: $0).components(separatedBy: ".").last ?? "" }
    }

    func testTheCurrentSchemaCarriesTheNewModelsAndKeepsTheOldOnes() {
        let names = entityNames(CurrentSchema.self)

        XCTAssertTrue(names.contains("MealLog"))
        XCTAssertTrue(names.contains("ChatMessage"))
        // `MealTick` deliberately survives alongside `MealLog`: ticking the planned meal is
        // still the common case, and migrating months of ticks would invent numbers.
        XCTAssertTrue(names.contains("MealTick"))
        XCTAssertTrue(entityNames(SchemaV1.self).allSatisfy(names.contains))
    }

    /// Every version needs a stage out of it except the newest. A version added without one
    /// opens the store, finds no route, and fails on a phone holding the only copy.
    func testEveryVersionHasAStageOutOfItExceptTheLast() {
        XCTAssertEqual(
            SwiftDataSchema.stages.count, SwiftDataSchema.schemas.count - 1,
            "a version added without a migration stage is a store that won't open"
        )
        XCTAssertTrue(
            SwiftDataSchema.schemas.last is CurrentSchema.Type,
            "the app has to open the newest version, not a middle one"
        )
    }

    /// SwiftData derives a version's checksum from its model definitions, so two versions
    /// with the same type list collide and the store refuses to open — which is a crash on
    /// launch holding the only copy of the logs. Cheap to assert, and it caught exactly
    /// this when `ChatMessage` grew a property.
    ///
    /// Fully qualified, unlike `entityNames`: V4 and V5 list the same twelve *entities* and
    /// differ only in which `SetLog` type they name, which is precisely the difference the
    /// checksum sees.
    func testNoTwoSchemaVersionsDeclareTheSameModels() {
        let signatures = SwiftDataSchema.schemas.map { version in
            version.models.map { String(reflecting: $0) }.sorted().joined(separator: ",")
        }
        XCTAssertEqual(
            Set(signatures).count, signatures.count,
            "two versions with an identical model list throw 'Duplicate version checksums detected'"
        )
    }

    func testSchemaV3AddsTheOverrideWithoutDisturbingV2() {
        let v2 = entityNames(SchemaV2.self)
        let v3 = entityNames(SchemaV3.self)
        XCTAssertTrue(v2.allSatisfy(v3.contains), "V3 must keep every V2 model")
        XCTAssertEqual(v3.count, v2.count + 1, "V3 adds exactly one model")
        XCTAssertTrue(v3.contains("DayShapeOverride"))
    }

    func testSchemaV4AddsCustomAndPinnedExercisesWithoutDisturbingV3() {
        let v3 = entityNames(SchemaV3.self)
        let v4 = entityNames(SchemaV4.self)
        XCTAssertTrue(v3.allSatisfy(v4.contains), "V4 must keep every V3 model")
        XCTAssertEqual(v4.count, v3.count + 2, "V4 adds exactly two models")
        XCTAssertTrue(v4.contains("CustomExercise"))
        XCTAssertTrue(v4.contains("PinnedExercise"))
    }

    /// V5 adds no entity. It swaps one type: V1–V4 name the frozen `SchemaV1.SetLog` so their
    /// checksums stay what they shipped as, and V5 names the live one with `loadType` and
    /// `bandTension`. Getting this wrong is not a failed test on a laptop — it is a phone that
    /// won't open the only copy of the logs, which is how it was found.
    func testSchemaV5SwapsSetLogForTheLiveTypeAndAddsNoEntity() {
        XCTAssertEqual(entityNames(SchemaV5.self).sorted(), entityNames(SchemaV4.self).sorted())

        XCTAssertTrue(
            SchemaV4.models.contains { $0 == SchemaV1.SetLog.self },
            "V1 through V4 must keep the SetLog shape they shipped with"
        )
        XCTAssertFalse(
            SchemaV4.models.contains { $0 == SetLog.self },
            "the live SetLog in a shipped version is what rewrote V4's checksum"
        )
        XCTAssertTrue(SchemaV5.models.contains { $0 == SetLog.self })
    }

    /// V6 adds the two per-exercise progression entities and changes nothing else.
    ///
    /// Two brand-new types is the one schema change this store takes cheaply — no frozen
    /// copy, no stage work — and asserting the count is what stops a later "while I'm here"
    /// property landing on a shipped model inside the same version bump. That is precisely
    /// the mistake `SchemaV5` exists to document.
    func testSchemaV6AddsTheProgressionModelsWithoutDisturbingV5() {
        let v5 = entityNames(SchemaV5.self)
        let v6 = entityNames(SchemaV6.self)

        XCTAssertTrue(v5.allSatisfy(v6.contains), "V6 must keep every V5 model")
        XCTAssertEqual(v6.count, v5.count + 2, "V6 adds exactly two models")
        XCTAssertTrue(v6.contains("ExerciseProgressState"))
        XCTAssertTrue(v6.contains("PainLog"))

        XCTAssertTrue(
            SchemaV6.models.contains { $0 == SetLog.self },
            "V6 carries the live SetLog forward from V5, unchanged"
        )
        XCTAssertEqual(String(describing: CurrentSchema.self), "SchemaV7")
    }

    func testTheContainerOpensWithTheMigrationPlanAttached() throws {
        // Opens an empty in-memory store directly under CurrentSchema with the migration
        // plan attached. This proves the migration plan is well-formed and the container
        // opens—it does not prove an on-disk V2 store upgrades in place, which no unit
        // test can reach. That verification only happens when a real stored file is opened
        // with the new app binary.
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            migrationPlan: SwiftDataSchema.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        context.insert(MealTick(mealID: "breakfast", date: .now))
        try context.save()
        let ticks = try context.fetch(FetchDescriptor<MealTick>())
        XCTAssertEqual(ticks.count, 1)
    }

    /// The one that would have caught it: a store **written to disk under V4** and reopened
    /// under the current schema.
    ///
    /// Every other schema test here opens an empty in-memory store, which proves the plan is
    /// well-formed and nothing about upgrading a file that already exists. The `loadType`
    /// change passed all of them and still left the phone unable to open its logs. Because V4
    /// is still declarable, the old store is reproducible in a test — the previous binary was
    /// never actually needed.
    func testAV4StoreOnDiskOpensUnderTheCurrentSchema() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("v4-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: url) }

        let session = UUID()
        do {
            let old = try ModelContainer(
                for: Schema(versionedSchema: SchemaV4.self),
                configurations: ModelConfiguration(url: url)
            )
            let context = ModelContext(old)
            context.insert(SchemaV1.SetLog(
                sessionID: session, exerciseID: "goblet_squat", exerciseName: "Goblet Squat",
                setIndex: 0, weight: 45, reps: 8, date: day(0)
            ))
            try context.save()
        }

        let migrated = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            migrationPlan: SwiftDataSchema.self,
            configurations: ModelConfiguration(url: url)
        )
        let sets = try ModelContext(migrated).fetch(FetchDescriptor<SetLog>())

        XCTAssertEqual(sets.count, 1, "the V4 row has to survive, it is the only copy")
        XCTAssertEqual(sets.first?.exerciseID, "goblet_squat")
        XCTAssertEqual(sets.first?.weight, 45)
        // Every row written before this existed was a weight, which is why the default is
        // right and the migration can be lightweight.
        XCTAssertEqual(sets.first?.loadType, "weight")
        XCTAssertNil(sets.first?.bandTension)
    }

    func testOverrideKeyIsUniquePerDayAndEvent() {
        let a = DayShapeOverride.key(dayKey: "2026-08-04", eventID: "dinner")
        let b = DayShapeOverride.key(dayKey: "2026-08-05", eventID: "dinner")
        let c = DayShapeOverride.key(dayKey: "2026-08-04", eventID: "snack")
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    // MARK: - Totals

    private func planned(_ slot: String, _ name: String, kcal: Int, protein: Int) -> Meal {
        Meal(
            slot: slot, name: name, items: [], proteinG: protein, kcal: kcal,
            nutrients: Nutrients(kcal: kcal, protein: protein, carbs: 0, fat: 0, calciumMg: 0)
        )
    }

    private var rows: [MealLog] { (try? context.fetch(FetchDescriptor<MealLog>())) ?? [] }
    private var ticks: [MealTick] { (try? context.fetch(FetchDescriptor<MealTick>())) ?? [] }

    func testTheDaysMacrosAddUpAndYesterdaysDoNot() {
        log(slot: "lunch", kcal: 500, protein: 25)
        log(slot: "dinner", kcal: 700, protein: 40)
        log(slot: "dinner", kcal: 999, protein: 99, on: day(-1))

        let today = LogStore.dayNutrients(logs: rows, ticks: [], planned: [], on: .now)

        XCTAssertEqual(today.total.kcal, 1200)
        XCTAssertEqual(today.total.macros.protein, 65)
        XCTAssertEqual(today.total.calciumMg, 400)
    }

    /// The regression this helper exists for.
    ///
    /// Breakfast was ticked off as the planned meal — the one-tap path, and the common one.
    /// The coach read only `MealLog` and told the user they'd eaten nothing all day, which
    /// is worse than saying nothing at all: it's a confident wrong number about food.
    func testATickedPlannedMealCountsAsEaten() {
        let breakfast = planned("breakfast", "Eggs and oats", kcal: 520, protein: 34)
        context.insert(MealTick(mealID: breakfast.id))
        try? context.save()

        let today = LogStore.dayNutrients(logs: [], ticks: ticks, planned: [breakfast], on: .now)

        XCTAssertEqual(today.total.kcal, 520)
        XCTAssertEqual(today.total.macros.protein, 34)
        XCTAssertGreaterThan(today.tickedCount, 0, "the tick has to be counted")
    }

    /// Ticking a meal and then photographing it is the normal order, not an edge case.
    /// Counting both would double the day.
    func testALoggedSlotSupersedesItsTickRatherThanAddingToIt() {
        let breakfast = planned("breakfast", "Eggs and oats", kcal: 520, protein: 34)
        context.insert(MealTick(mealID: breakfast.id))
        log(slot: "breakfast", kcal: 610, protein: 38)

        let today = LogStore.dayNutrients(logs: rows, ticks: ticks, planned: [breakfast], on: .now)

        XCTAssertEqual(today.total.kcal, 610, "the logged number wins outright")
        XCTAssertEqual(today.total.macros.protein, 38)
        XCTAssertEqual(today.tickedCount, 0, "nothing was left counted as a tick")
    }

    func testTicksAndLogsInDifferentSlotsBothCount() {
        let breakfast = planned("breakfast", "Eggs and oats", kcal: 520, protein: 34)
        context.insert(MealTick(mealID: breakfast.id))
        log(slot: "lunch", kcal: 700, protein: 45)

        let today = LogStore.dayNutrients(logs: rows, ticks: ticks, planned: [breakfast], on: .now)

        XCTAssertEqual(today.total.kcal, 1220)
        XCTAssertEqual(today.total.macros.protein, 79)
    }

    /// A planned meal now carries all of it, which is what stopped the coach having to call
    /// three of the day's five numbers unknown.
    func testATickedMealContributesEveryMacroTheCatalogKnows() {
        let breakfast = Meal(
            slot: "breakfast", name: "Eggs and oats", items: [], proteinG: 34, kcal: 520,
            nutrients: Nutrients(kcal: 520, protein: 34, carbs: 52, fat: 16, calciumMg: 380)
        )
        context.insert(MealTick(mealID: breakfast.id))
        try? context.save()

        let today = LogStore.dayNutrients(logs: [], ticks: ticks, planned: [breakfast], on: .now)

        XCTAssertEqual(today.total.macros.carbs, 52)
        XCTAssertEqual(today.total.macros.fat, 16)
        XCTAssertEqual(today.total.calciumMg, 380)
    }

    /// Pills are most of the day's vitamin D and magnesium. A micronutrient total that
    /// counted only food would be wrong in the direction that matters — under a ceiling.
    func testSupplementsTakenTodayCountTowardTheMicronutrients() {
        let d3 = supplement("d3_k2", provides: ["vitamin_d_iu": 1000, "vitamin_k2_mcg": 120])
        context.insert(SupplementTick(supplementID: "d3_k2"))
        try? context.save()

        let today = LogStore.dayNutrients(
            logs: [], ticks: [], planned: [],
            supplements: [d3],
            supplementTicks: (try? context.fetch(FetchDescriptor<SupplementTick>())) ?? [],
            on: .now
        )

        XCTAssertEqual(today.fromSupplements.micros["vitamin_d_iu"], 1000)
        XCTAssertEqual(today.total.micros["vitamin_k2_mcg"], 120)
        XCTAssertEqual(today.total.kcal, 0, "a capsule is not a meal")
    }

    func testASupplementNotTickedContributesNothing() {
        let d3 = supplement("d3_k2", provides: ["vitamin_d_iu": 1000])

        let today = LogStore.dayNutrients(
            logs: [], ticks: [], planned: [], supplements: [d3], supplementTicks: [], on: .now
        )

        XCTAssertTrue(today.fromSupplements.micros.isEmpty)
    }

    func testYesterdaysTickDoesNotCountToday() {
        let breakfast = planned("breakfast", "Eggs and oats", kcal: 520, protein: 34)
        context.insert(MealTick(mealID: breakfast.id, date: day(-1)))
        try? context.save()

        XCTAssertEqual(
            LogStore.dayNutrients(logs: [], ticks: ticks, planned: [breakfast], on: .now).total.kcal,
            0
        )
    }

    // MARK: - Prior meals

    /// A number the user fixed by hand is evidence. A number the model produced that nobody
    /// looked at is the model's opinion handed back to it, so corrected rows come first.
    func testCorrectedMealsAreOfferedBeforeUneditedOnes() {
        log(slot: "dinner", note: "untouched", on: day(-1))
        log(slot: "dinner", note: "corrected", edited: true, on: day(-2))
        log(slot: "lunch", note: "wrong slot", edited: true, on: day(-1))

        let priors = LogStore.priorMeals(slot: "dinner", before: .now, in: context)

        XCTAssertEqual(priors.first?.note, "corrected")
        XCTAssertEqual(priors.count, 2, "another slot's portions aren't evidence for this one")
    }

    func testPriorMealsIgnoreAnythingLoggedLater() {
        log(slot: "dinner", note: "later", on: day(1))
        XCTAssertTrue(LogStore.priorMeals(slot: "dinner", before: .now, in: context).isEmpty)
    }

    // MARK: - Repeats

    /// The gap slot matching can't close: the same dish is the same dish wherever it was
    /// eaten, and "dinner" is not a description of food.
    func testTheSameDishInAnotherSlotIsOfferedAsARepeat() {
        let lunch = log(slot: "lunch", note: "dal and two rotis", on: day(-2))
        log(slot: "dinner", note: "grilled chicken salad", on: day(-1))

        let found = LogStore.similarMeals(
            to: "dal and two rotis", slot: "dinner", among: allMeals(), before: .now
        )

        XCTAssertEqual(found.map(\.id), [lunch.id])
    }

    func testAMealLoggedLaterIsNeverARepeatOfAnEarlierOne() {
        log(slot: "dinner", note: "dal and two rotis", on: day(1))
        XCTAssertTrue(
            LogStore.similarMeals(
                to: "dal and two rotis", slot: "dinner", among: allMeals(), before: .now
            ).isEmpty
        )
    }

    func testAnEmptyNoteOffersNoRepeats() {
        log(slot: "dinner", note: "dal and two rotis", on: day(-1))
        XCTAssertTrue(
            LogStore.similarMeals(to: "", slot: "dinner", among: allMeals(), before: .now).isEmpty
        )
    }

    /// The photo is gone; the model's sentence about it is what a past meal is recognised
    /// by, and it is the half a note may not repeat.
    func testAMealIsMatchedOnWhatTheModelSawAndNotOnlyOnTheNote() {
        let row = log(slot: "dinner", note: "", on: day(-1))
        row.estimateJSON = #"{"described":"a bowl of dal with two rotis","kcal":620}"#
        try? context.save()

        let found = LogStore.similarMeals(
            to: "dal and rotis", slot: "dinner", among: allMeals(), before: .now
        )

        XCTAssertEqual(found.map(\.id), [row.id])
    }

    func testSearchTextCarriesBothHalvesOfWhatWasSaid() {
        let row = log(slot: "dinner", note: "extra ghee", on: day(-1))
        row.estimateJSON = #"{"described":"a bowl of dal","kcal":620}"#
        try? context.save()

        XCTAssertTrue(row.searchText.contains("dal"), "what the model saw")
        XCTAssertTrue(row.searchText.contains("ghee"), "and what the photo couldn't show")
    }

    // MARK: - Export

    func testTheExportCarriesBothTheEstimateAndTheCorrection() throws {
        let row = log(slot: "dinner", kcal: 780, protein: 31, note: "two rotis", edited: true)
        row.estimateJSON = #"{"kcal":620}"#
        row.modelID = "test/model"
        try context.save()

        let payload = try LogExport.build(context: context, planGenerated: "2026-07-31")
        let meal = try XCTUnwrap(payload.meals.first)

        XCTAssertEqual(meal.kcal, 780, "the live macros are what it was corrected to")
        XCTAssertTrue(meal.estimate.contains("620"), "and the model's own answer travels beside it")
        XCTAssertTrue(meal.edited)
        XCTAssertEqual(meal.model, "test/model")
        XCTAssertEqual(meal.note, "two rotis")
    }

    /// The key lives in the Keychain rather than SwiftData precisely so the export can't
    /// reach it. This is the assertion that keeps that true when the payload grows.
    func testTheExportCannotLeakTheKey() throws {
        Keychain.write("sk-or-v1-not-a-real-key", to: "openrouter.api-key")
        defer { Keychain.delete("openrouter.api-key") }
        log()

        let data = try JSONEncoder().encode(LogExport.build(context: context, planGenerated: "2026-07-31"))
        let text = String(data: data, encoding: .utf8) ?? ""

        XCTAssertFalse(text.contains("sk-or-v1"))
        XCTAssertFalse(text.lowercased().contains("apikey"))
        XCTAssertFalse(text.lowercased().contains("keychain"))
    }

    // MARK: - Photos

    /// Photos left by the build that kept them are deleted outright, and the rows that named
    /// one are flagged in the same pass — a file that vanishes without the flag reads as a
    /// store that lost something rather than as a design.
    func testLegacyPhotosArePurgedAndTheirRowsFlagged() throws {
        let directory = MealPhoto.legacyDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("old.jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: file)

        let row = log()
        row.photoFilename = "old.jpg"
        row.estimateJSON = #"{"kcal":600,"described":"A bowl of dal and two rotis."}"#
        try context.save()

        LogStore.purgeMealPhotos(in: context)

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the image is gone")
        XCTAssertTrue(row.photoDeleted)
        XCTAssertEqual(row.kcal, 600, "the numbers are not")
        XCTAssertTrue(
            row.estimateJSON.contains("bowl of dal"),
            "and neither is the description, which is what the photo left behind"
        )
    }

    func testPurgingWithNothingOnDiskIsHarmless() {
        MealPhoto.purgeLegacyFiles()
        let row = log()

        LogStore.purgeMealPhotos(in: context)

        XCTAssertFalse(row.photoDeleted, "a row that never had a photo isn't flagged as losing one")
    }

    /// The description is stored inside `estimateJSON`, which is a plain text column — which
    /// is exactly why it could be added at all. A new property on `MealLog` would have
    /// needed a schema version this store can't express.
    func testTheDescriptionSurvivesARoundTripThroughTheStoredEstimate() throws {
        let estimate = MealEstimate(
            items: [.init(name: "Dal", portion: "1 bowl", kcal: 300, proteinG: 14)],
            kcal: 620, proteinG: 24, confidence: .medium,
            uncertainty: "Couldn't tell how much ghee.",
            described: "A steel bowl of yellow dal with two rotis and a wedge of lime."
        )
        let row = log()
        row.estimateJSON = String(data: try JSONEncoder().encode(estimate), encoding: .utf8) ?? ""
        try context.save()

        let restored = try OpenRouterClient.decode(MealEstimate.self, from: row.estimateJSON)
        XCTAssertEqual(restored.described, estimate.described)
        XCTAssertEqual(restored, estimate)
    }

    // MARK: - Chat

    func testTheThreadIsOrderedAndClearable() {
        context.insert(ChatMessage(fromUser: true, text: "first", date: day(-1)))
        context.insert(ChatMessage(fromUser: false, text: "second"))
        try? context.save()

        XCTAssertEqual(LogStore.chatThread(in: context).map(\.text), ["first", "second"])

        LogStore.clearChat(in: context)
        XCTAssertTrue(LogStore.chatThread(in: context).isEmpty)
    }
}
