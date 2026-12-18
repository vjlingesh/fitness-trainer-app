import Foundation

/// How much recovery each body-map group still owes, as a 0...1 value.
///
/// Heat is recovery debt, not exposure count: a group is full on the hour it was loaded and
/// falls to nothing once its own recovery window has passed. The window is per group —
/// `recoveryHours` in `body.yaml` — because abs turn over in about a day and glutes take
/// three, and one flat window for the whole body made a group trained twice a week sit at
/// full red permanently.
///
/// Cold still means "train this": under the old reading because the group was neglected,
/// under this one because it has recovered. The action is the same, which is what let the
/// meaning change without the screen changing its purpose.
enum MuscleHeat {

    /// The longest window any group declares, so a caller knows how far back to fetch.
    /// Read off the map rather than hard-coded — `body.yaml` is the source.
    static func lookback(_ body: BodyMap) -> TimeInterval {
        (body.groups.map(\.recoveryHours).max() ?? 72) * 3600
    }

    /// How many days of history `lastTrained` reaches back over. Unrelated to recovery:
    /// this one answers "when did I last touch this at all", and a group untrained for two
    /// months is exactly what it exists to show.
    static let lastTrainedLookbackDays = 90

    static func heat(records: [TrainingRecord], body: BodyMap, now: Date = .now) -> [String: Double] {
        let groupForMuscle = body.groupForMuscle
        let recoveryHours = body.recoveryHoursByGroup
        var out: [String: Double] = [:]

        for record in records {
            let elapsedHours = now.timeIntervalSince(record.date) / 3600
            guard elapsedHours >= 0 else { continue }   // a future stamp owes nothing yet
            for group in Set(record.muscles.compactMap { groupForMuscle[$0] }) {
                guard let window = recoveryHours[group], window > 0 else { continue }
                let remaining = 1 - (elapsedHours / window)
                guard remaining > 0 else { continue }
                out[group, default: 0] += remaining * record.intensity
            }
        }

        // Debt accumulates across sessions and is returned RAW: a group hit twice inside its
        // window owes about twice what one hit owes, and the number says so.
        //
        // This used to end in `min(1, $0)`, which cost the map its top half. Two hits and
        // three hits were the same colour, and a group above 1 sat at full red — visibly
        // unchanged — until it fell back under 1, so cooling that was happening could not be
        // seen happening.
        //
        // The two consumers now say which meaning they want: `shown` grades it for the body
        // map, `debtByMuscle` clamps it for the engine. Neither inherits the other's by
        // accident, which is what the shared clamp used to arrange.
        return out
    }

    /// Raw debt compressed into the 0...1 the colour ramp wants.
    ///
    /// Strictly increasing and asymptotic to 1, so there is no flat top: any decay in the raw
    /// number moves the colour the same hour it happens.
    ///
    /// One full-intensity hit reads 0.55 rather than 1. That is the trade the gradient buys
    /// and it is the point — maximum now means genuinely hammered rather than "trained once",
    /// which is what leaves room for a second and a third hit to say anything at all.
    static func shown(_ debt: Double) -> Double {
        1 - exp(-0.8 * max(0, debt))
    }

    /// Days since a group was last trained, for the tap-to-inspect detail and the ready
    /// list. Deliberately still day-granular and independent of recovery: it answers a
    /// different question from `heat`, and a group at zero heat can be one that recovered
    /// yesterday or one that has never been touched.
    static func lastTrained(records: [TrainingRecord], body: BodyMap, now: Date = .now) -> [String: Int] {
        let groupForMuscle = body.groupForMuscle
        let today = Calendar.current.startOfDay(for: now)
        var out: [String: Int] = [:]
        for record in records.sorted(by: { $0.date > $1.date }) {
            let days = Int(today.timeIntervalSince(Calendar.current.startOfDay(for: record.date)) / 86_400)
            for group in Set(record.muscles.compactMap { groupForMuscle[$0] }) where out[group] == nil {
                out[group] = max(0, days)
            }
        }
        return out
    }

    /// Recovery debt per *muscle name* rather than per group, which is the form the
    /// adaptive engine wants: it picks exercises, and an exercise names muscles.
    static func debtByMuscle(records: [TrainingRecord], body: BodyMap, now: Date = .now) -> [String: Double] {
        let byGroup = heat(records: records, body: body, now: now)
        var out: [String: Double] = [:]
        for group in body.groups {
            guard let debt = byGroup[group.id] else { continue }
            // The engine's contract is 0...1: `AdaptiveEngine.score` discounts by this and
            // `restingThreshold` compares against it. Clamping here is exactly what `heat`
            // used to do internally, so every engine decision is unchanged by the gradient.
            let clamped = min(1, debt)
            for member in group.members { out[member] = clamped }
        }
        return out
    }
}
