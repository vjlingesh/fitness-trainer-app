import XCTest
@testable import FitnessTrainer

@MainActor
final class PlanStoreTests: XCTestCase {

    private func loadPlanData() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FitnessTrainer/Resources/plan.json")
        return try Data(contentsOf: url)
    }

    private func loadPlan() throws -> Plan {
        try JSONDecoder().decode(Plan.self, from: try loadPlanData())
    }

    /// A plan with no measured RMR, the true no-regression case: `EnergyTarget.targets`
    /// only ever returns `inputs.fallback` when `rmr` is nil, not merely when scale
    /// readings are absent. Nulled explicitly so the test holds whatever the bundled
    /// catalog carries.
    private func loadPlanWithoutRmr() throws -> Plan {
        let raw = try JSONSerialization.jsonObject(with: try loadPlanData())
        guard var json = raw as? [String: Any], var metrics = json["metrics"] as? [String: Any] else {
            throw XCTSkip("plan.json missing expected metrics shape")
        }
        metrics["rmr"] = NSNull()
        json["metrics"] = metrics
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(Plan.self, from: data)
    }

    func testTargetsFallsBackWithNoRmr() throws {
        let store = PlanStore(plan: try loadPlanWithoutRmr())
        let result = store.targets(readings: [], sessionKinds: [], on: .now)
        XCTAssertEqual(result.kcal, store.plan.nutrition.targets.kcal)
    }

    /// The same plan with `metrics.scans` emptied - a catalog with no scans, which is a
    /// supported state until a DEXA exists, and the one where an uncorrected reading used to be the *only* lean figure on offer.
    private func loadPlanWithoutScans() throws -> Plan {
        let raw = try JSONSerialization.jsonObject(with: try loadPlanData())
        guard var json = raw as? [String: Any], var metrics = json["metrics"] as? [String: Any] else {
            throw XCTSkip("plan.json missing expected metrics shape")
        }
        metrics["scans"] = []
        json["metrics"] = metrics
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(Plan.self, from: data)
    }

    /// A reading the calibration cannot correct must not move the energy target. It used to:
    /// `.uncalibrated` fell through to the *raw* scale body fat, which reads lean mass many pounds
    /// above the scan-projected figure and scaled the RMR up by hundreds of kcal - the exact
    /// error the feature exists to remove, feeding the number it exists to compute.
    ///
    /// kcal and protein are the assertions: both are functions of lean mass. Fat and carbs
    /// legitimately track scale *bodyweight*, which is trusted (a small constant bias, not a
    /// double-digit error)
    /// and never feeds RMR scaling.
    func testAnUncalibratedReadingDoesNotMoveTheTarget() throws {
        for plan in [try loadPlan(), try loadPlanWithoutScans()] {
            let store = PlanStore(plan: plan)
            let uncalibrated = ScaleReading(date: .now, weightLb: 160.0, bodyFatPct: 18.0, source: "manual")
            let withReading = store.targets(readings: [uncalibrated], sessionKinds: [], on: .now)
            let without = store.targets(readings: [], sessionKinds: [], on: .now)
            XCTAssertEqual(withReading.kcal, without.kcal)
            XCTAssertEqual(withReading.proteinG, without.proteinG)
        }
    }
}
