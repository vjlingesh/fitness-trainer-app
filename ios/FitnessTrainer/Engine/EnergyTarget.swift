import Foundation

/// Daily energy and macro targets from measured RMR, today's session, and the phase's
/// deficit. Pure: values in, `Nutrition.Targets` out.
///
/// `TrainingRecord.intensity` is never read here — that scales recovery debt only, a
/// distinct thing from what a session costs in energy (see this repo's CLAUDE.md, "the four
/// distinctions"). This file owns its own kcal-by-kind table.
enum EnergyTarget {

    struct Inputs {
        let rmr: Rmr?
        /// Latest known lean mass in lb — from a calibrated scan or a corrected reading.
        /// Nil falls back to the RMR's own test-day lean mass (no scaling).
        let currentLeanLb: Double?
        /// The kinds of credits-exposure slots resolved for today (SessionResolver's output).
        let sessionKindsToday: [String]
        let deficitKcal: Int
        let bodyweightLb: Double
        let fallback: Nutrition.Targets
    }

    /// Flat kcal added per session of this kind, present today. A rough estimate — corrected
    /// over time by TrendCorrection rather than claimed precise here.
    private static let sessionKcalByKind: [String: Int] = [
        "strength": 350,
        "class": 400,
        "cardio": 300,
        "mobility": 80,
    ]

    private static let proteinGPerKgLean = 2.7
    private static let fatGPerLb = 0.35

    /// Floor 2: never more than this many kcal below computed maintenance. Not a guess —
    /// `nutrition.yaml`'s own notes cite Murphy & Koehler finding lean-mass gain falls to
    /// zero around a 500 kcal/day deficit, so a bigger real deficit than this defeats the
    /// plan's purpose even before it puts the target under RMR.
    private static let maxDeficitBelowMaintenanceKcal = 500

    static func targets(_ inputs: Inputs) -> Nutrition.Targets {
        guard let rmr = inputs.rmr else { return inputs.fallback }

        let leanLb = inputs.currentLeanLb ?? rmr.leanLbAtTest
        let scaledRmr = rmr.kcal.double * (leanLb / rmr.leanLbAtTest)
        let maintenance = scaledRmr * rmr.nonExerciseFactor
        let sessionCost = inputs.sessionKindsToday.reduce(0) { $0 + (sessionKcalByKind[$1] ?? 0) }
        let rawKcal = maintenance + sessionCost.double - inputs.deficitKcal.double

        // Floor 1: never below measured (lean-scaled) RMR. Eating under RMR is the
        // physiological red line, and unlike the maintenance estimate below, this is
        // measured (indirect calorimetry) rather than looked up from an activity-level
        // dropdown — no named constant, `scaledRmr` above already *is* the measured value.
        // Whichever floor is higher wins.
        let maintenanceFloor = maintenance - Double(maxDeficitBelowMaintenanceKcal)
        let flooredKcal = max(rawKcal, scaledRmr, maintenanceFloor)
        let kcal = Int(flooredKcal.rounded())

        let leanKg = leanLb * 0.453592
        let proteinG = Int((proteinGPerKgLean * leanKg).rounded())
        let fatG = Int((fatGPerLb * inputs.bodyweightLb).rounded())
        let remainingKcal = kcal - (4 * proteinG) - (9 * fatG)
        // Clamping here can break the 4/4/9 kcal reconstruction the Python side tests for its
        // own static targets — if protein and fat alone already exceed kcal, carbs floors at 0
        // and the sum no longer equals `kcal`. Accepted: unreachable with this catalog's real
        // values, and if it is ever reached, protein and fat are the floors worth protecting.
        let carbsG = max(0, Int((Double(remainingKcal) / 4).rounded()))

        let nutrients = Nutrients(
            kcal: kcal,
            macros: .init(protein: proteinG, carbs: carbsG, fat: fatG)
        )
        return Nutrition.Targets(
            kcal: kcal, proteinG: proteinG, carbsG: carbsG, fatG: fatG,
            notes: inputs.fallback.notes, nutrients: nutrients
        )
    }
}

private extension Int {
    var double: Double { Double(self) }
}
