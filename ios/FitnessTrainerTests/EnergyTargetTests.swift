import XCTest
@testable import FitnessTrainer

final class EnergyTargetTests: XCTestCase {

    private let fallback = Nutrition.Targets(
        kcal: 2050, proteinG: 140, carbsG: 220, fatG: 68, notes: "",
        nutrients: Nutrients(kcal: 2050, macros: .init(protein: 140, carbs: 220, fat: 68))
    )

    func testNoRmrReturnsFallbackUnchanged() {
        let result = EnergyTarget.targets(.init(
            rmr: nil, currentLeanLb: nil, sessionKindsToday: [],
            deficitKcal: 250, bodyweightLb: 160, fallback: fallback
        ))
        XCTAssertEqual(result.kcal, fallback.kcal)
        XCTAssertEqual(result.proteinG, fallback.proteinG)
    }

    func testRmrDrivesRestDayTarget() {
        let rmr = Rmr(
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.2
        )
        let result = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 120.0, sessionKindsToday: [],
            deficitKcal: 250, bodyweightLb: 160.0, fallback: fallback
        ))
        // 1600 * 1.2 - 250 = 1670. Within both floors (RMR 1600, maintenance-500 = 1420).
        XCTAssertEqual(result.kcal, 1670, accuracy: 5)
    }

    func testLeanScalingAdjustsRmr() {
        let rmr = Rmr(
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.2
        )
        let result = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 122.0, sessionKindsToday: [],
            deficitKcal: 250, bodyweightLb: 160.0, fallback: fallback
        ))
        // scaled RMR = 1600 * 122/120 ~= 1626.7; * 1.2 - 250 = 1702
        XCTAssertEqual(result.kcal, 1702, accuracy: 5)
    }

    func testSessionKindAddsCost() {
        let rmr = Rmr(
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.2
        )
        let rest = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 120.0, sessionKindsToday: [],
            deficitKcal: 250, bodyweightLb: 160.0, fallback: fallback
        ))
        let training = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 120.0, sessionKindsToday: ["strength"],
            deficitKcal: 250, bodyweightLb: 160.0, fallback: fallback
        ))
        XCTAssertGreaterThan(training.kcal, rest.kcal)
    }

    func testProteinScalesWithLeanMass() {
        let rmr = Rmr(
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.2
        )
        let result = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 122.0, sessionKindsToday: [],
            deficitKcal: 250, bodyweightLb: 160.0, fallback: fallback
        ))
        // 122 lb = 55.34 kg; 2.7 g/kg ~= 149 g
        XCTAssertEqual(result.proteinG, 149, accuracy: 3)
    }

    func testMacrosReconcileWithKcal() {
        let rmr = Rmr(
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.2
        )
        let result = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 122.0, sessionKindsToday: ["strength"],
            deficitKcal: 250, bodyweightLb: 160.0, fallback: fallback
        ))
        let implied = 4 * result.proteinG + 4 * result.carbsG + 9 * result.fatG
        XCTAssertEqual(implied, result.kcal, accuracy: 10)
    }

    // MARK: - Floors

    func testDeficitCannotDropBelowMeasuredRmr() {
        let rmr = Rmr(
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.2
        )
        // maintenance = 1600 * 1.2 = 1920. A 1000 kcal deficit would put the raw
        // arithmetic (920) far under both RMR (1600) and maintenance-500 (1420); RMR
        // is the higher floor here, so it should win.
        let result = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 120.0, sessionKindsToday: [],
            deficitKcal: 1000, bodyweightLb: 160.0, fallback: fallback
        ))
        XCTAssertEqual(result.kcal, 1600, accuracy: 1)
    }

    func testDeficitCannotExceedFiveHundredBelowMaintenance() {
        let rmr = Rmr(
            // A high non-exercise factor relative to RMR keeps maintenance well above RMR,
            // so RMR (1600) sits below maintenance-500 (1900) and can't be the binding floor
            // — isolating the 500 kcal-below-maintenance floor.
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.5
        )
        // maintenance = 1600 * 1.5 = 2400. A 700 kcal deficit puts raw arithmetic at 1700,
        // above RMR (1600, not binding — 1700 > 1600) and under maintenance-500 (1900).
        // The maintenance floor (1900) is higher than the raw value and should win.
        let result = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 120.0, sessionKindsToday: [],
            deficitKcal: 700, bodyweightLb: 160.0, fallback: fallback
        ))
        XCTAssertEqual(result.kcal, 1900, accuracy: 1)
    }

    func testNormalDeficitIsUnaffectedByFloors() {
        // Same as testRmrDrivesRestDayTarget: a normal 250 kcal deficit stays well clear of
        // both floors (RMR 1600, maintenance-500 = 1420), so the floors must not touch it.
        let rmr = Rmr(
            kcal: 1600, date: "2025-01-10", method: "indirect_calorimetry",
            weightLbAtTest: 160.0, leanLbAtTest: 120.0, nonExerciseFactor: 1.2
        )
        let result = EnergyTarget.targets(.init(
            rmr: rmr, currentLeanLb: 120.0, sessionKindsToday: [],
            deficitKcal: 250, bodyweightLb: 160.0, fallback: fallback
        ))
        XCTAssertEqual(result.kcal, 1670, accuracy: 5)
    }
}
