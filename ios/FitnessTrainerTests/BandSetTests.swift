import SwiftData
import XCTest
@testable import FitnessTrainer

/// A band set has to survive a real store, and a band history has to stay separate from a
/// weighted one.
final class BandSetTests: XCTestCase {

    /// An on-disk store rather than an in-memory one, because the question is whether the
    /// added attributes survive being written and read back through a file — which is what
    /// the phone does and what an in-memory container never exercises.
    private func onDiskContainer() throws -> (ModelContainer, URL) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("band-\(UUID().uuidString).store")
        let container = try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            migrationPlan: SwiftDataSchema.self,
            configurations: ModelConfiguration(url: url)
        )
        return (container, url)
    }

    @MainActor
    func testABandSetSurvivesBeingWrittenAndReadBackFromDisk() throws {
        let (container, url) = try onDiskContainer()
        defer { try? FileManager.default.removeItem(at: url) }

        let context = container.mainContext
        context.insert(SetLog(
            sessionID: UUID(), exerciseID: "external_rotation", exerciseName: "External Rotation",
            setIndex: 1, weight: 0, reps: 15,
            loadType: "band", bandTension: "MEDIUM"
        ))
        try context.save()

        let read = try context.fetch(FetchDescriptor<SetLog>())
        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read.first?.loadType, "band")
        XCTAssertEqual(read.first?.bandTension, "MEDIUM")
        XCTAssertEqual(read.first?.weight, 0, "a band set stores no weight")
    }

    @MainActor
    func testASetWrittenWithoutALoadTypeReadsBackAsAWeight() throws {
        // The default is what every row already in the store will get when the attributes are
        // added underneath it. If this were nil or empty, the existing history would stop
        // matching any load type and quietly vanish from personal records.
        let (container, url) = try onDiskContainer()
        defer { try? FileManager.default.removeItem(at: url) }

        let context = container.mainContext
        context.insert(SetLog(
            sessionID: UUID(), exerciseID: "rdl", exerciseName: "RDL",
            setIndex: 1, weight: 135, reps: 5
        ))
        try context.save()

        let read = try context.fetch(FetchDescriptor<SetLog>()).first
        XCTAssertEqual(read?.loadType, "weight")
        XCTAssertNil(read?.bandTension)
    }

    func testTheSameExerciseIsAWeightInTheGymAndABandAtHome() throws {
        // Why load type is asked per variant. 27 of the 29 band exercises here use a weight
        // in the gym.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
        let split = plan.exercises.filter { $0.loadHome == "band" && $0.loadGym != "band" }
        XCTAssertFalse(split.isEmpty, "the catalog no longer distinguishes gym from home load")

        let rdl = plan.exercises.first { $0.id == "rdl" }
        XCTAssertEqual(rdl?.loadType(gymOpen: true), .weight)
        XCTAssertEqual(rdl?.loadType(gymOpen: false), .band)
    }

    func testEveryBandExerciseSaysSoAndNamesABand() throws {
        // The catalog's two statements about the same fact, checked from the app's side too.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
        for exercise in plan.exercises where exercise.loadHome == "band" {
            XCTAssertFalse(
                exercise.homeEquipment.filter { $0.hasSuffix("_band") }.isEmpty,
                "\(exercise.id) is a band at home but names no band in homeEquipment"
            )
        }
    }

    // MARK: - Two histories, not one

    private func weightSet(_ lb: Double, _ reps: Int) -> SetLog {
        SetLog(sessionID: UUID(), exerciseID: "rdl", exerciseName: "RDL",
               setIndex: 1, weight: lb, reps: reps)
    }

    private func bandSet(_ t: BandTension, _ reps: Int) -> SetLog {
        SetLog(sessionID: UUID(), exerciseID: "rdl", exerciseName: "RDL",
               setIndex: 1, weight: 0, reps: reps,
               loadType: "band", bandTension: t.rawValue)
    }

    func testABandPRNeverCompetesWithAWeightedPR() {
        // There is no pound value for a medium band. Ranking them together would put a
        // fictional number at the top of the history.
        let all = [weightSet(135, 5), bandSet(.xHeavy, 20)]
        XCTAssertEqual(LogStore.personalRecord(all, exerciseID: "rdl", loadType: .weight)?.weight, 135)
        XCTAssertEqual(
            LogStore.personalRecord(all, exerciseID: "rdl", loadType: .band)?.bandTension,
            BandTension.xHeavy.rawValue
        )
    }

    func testTheBandPRIsTheHeaviestBandWithRepsBreakingTheTie() {
        let all = [bandSet(.light, 30), bandSet(.heavy, 8), bandSet(.heavy, 12)]
        let pr = LogStore.personalRecord(all, exerciseID: "rdl", loadType: .band)
        XCTAssertEqual(pr?.bandTension, BandTension.heavy.rawValue)
        XCTAssertEqual(pr?.reps, 12)
    }

    func testAskingForABandHistoryWhenOnlyWeightsExistReturnsNothing() {
        XCTAssertNil(LogStore.personalRecord([weightSet(135, 5)], exerciseID: "rdl", loadType: .band))
    }

    // MARK: - Progressing a band

    func testARecoveredBandSuggestsTheNextBandUp() {
        let advice = OverloadSuggestion.suggestBand(
            pr: bandSet(.light, 12), muscles: ["hamstrings"], recovery: [:]
        )
        XCTAssertTrue(advice.contains("medium"), advice)
    }

    func testTheHeaviestBandSuggestsRepsBecauseThereIsNoNextBand() {
        // The case a numeric stepper never has: the scale runs out. "Try the next band up" at
        // extra-heavy is advice that can't be followed.
        let advice = OverloadSuggestion.suggestBand(
            pr: bandSet(.xHeavy, 12), muscles: ["hamstrings"], recovery: [:]
        )
        XCTAssertTrue(advice.contains("heaviest band"), advice)
        XCTAssertTrue(advice.contains("reps"), advice)
    }

    func testAHotMuscleHoldsTheBandRatherThanAdvancingIt() {
        let advice = OverloadSuggestion.suggestBand(
            pr: bandSet(.medium, 12), muscles: ["hamstrings"], recovery: ["hamstrings": 0.95]
        )
        XCTAssertTrue(advice.contains("Still recovering"), advice)
    }

    func testABandSetWithNoTensionAsksForOneInsteadOfGuessing() {
        let orphan = bandSet(.medium, 10)
        orphan.bandTension = nil
        let advice = OverloadSuggestion.suggestBand(
            pr: orphan, muscles: ["hamstrings"], recovery: [:]
        )
        XCTAssertTrue(advice.contains("No band recorded"), advice)
    }

    func testABandSetPrintsItsTensionNotAWeight() {
        XCTAssertEqual(ExerciseBlock.format(bandSet(.medium, 12)), "M×12")
        XCTAssertEqual(ExerciseBlock.format(weightSet(135, 5)), "135×5")
    }
}
