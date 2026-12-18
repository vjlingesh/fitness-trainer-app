import Foundation

/// One completed piece of training, flattened out of SwiftData so the engine stays pure
/// and testable.
struct TrainingRecord: Hashable {
    let date: Date
    let muscles: [String]
    /// How much load this put through those muscles, 0...1. Only recovery debt reads it —
    /// a weekly exposure is counted per session, never weighted — so it defaults to a full
    /// dose and every existing caller keeps the meaning it had.
    let intensity: Double

    init(date: Date, muscles: [String], intensity: Double = 1) {
        self.date = date
        self.muscles = muscles
        self.intensity = intensity
    }

    /// Recovery cost by session kind. An hour of yin warms the hips without leaving them
    /// needing three days, so mobility banks a fraction of the debt loaded work does.
    /// Deliberately not the same distinction as `countsAsTraining` or `countsAsLoad`:
    /// those are yes/no questions about a session, this is how hard it hit.
    static func intensity(forKind kind: String) -> Double {
        switch kind {
        case "mobility", "cardio": return 0.35
        default: return 1
        }
    }
}

/// Decides what today's session should be, given what actually happened this week.
///
/// Pure: no storage, no clock of its own, no SwiftUI. Everything it needs is an argument,
/// which is what makes it unit-testable.
enum AdaptiveEngine {

    /// The most sessions to train in one week. Chasing muscle coverage must not turn into
    /// seven hard days.
    static let hardDayCap = 5

    /// A rest day is only interrupted when a muscle is this many exposures behind.
    static let restDayInterruptThreshold = 2

    /// Outstanding recovery debt at or above which a muscle counts as "still resting" for
    /// wording and for the rest-day guard. Half a window: past that a muscle has had the
    /// larger part of its recovery and a second dose is a judgement call, not a mistake.
    static let restingThreshold: Double = 0.5

    /// What an advised-against exercise's score is multiplied by while the engine is choosing
    /// between candidates. A discount and not an exclusion, exactly as `recovery` is: a muscle
    /// three exposures behind and advised against should still beat one that is neither. What
    /// changes is which of two otherwise-equal candidates gets reached for.
    static let advisoryDiscount = 0.25

    /// How many exercises a rebuilt session contains.
    static let minExercises = 5
    static let maxExercises = 8

    /// What a covered muscle is worth when it is *not* in the remaining deficit, under a time
    /// box only.
    ///
    /// Compound preference is already most of `score`: `base` sums over the exercise's
    /// muscles, so a three-muscle lift already scores roughly three times a curl when all
    /// three are behind. A muscle-count multiplier on top would count compoundness twice and
    /// could plausibly outrank deficit. The real gap is narrower — a compound covering three
    /// muscles where only one is behind scores the same as an isolation on that one, though
    /// under time pressure it trains the other two for free.
    ///
    /// 0.2 sits well below one exposure of real deficit (1.0), so this breaks ties and can
    /// never promote an exercise over one that is actually behind.
    static let coverageBonus = 0.2

    struct Session {
        /// The template slot this is based on. Nil only when nothing is scheduled at all.
        let slot: Slot?
        /// Exercises to perform. Empty for classes and rest days.
        let exercises: [Exercise]
        /// Why this differs from the template. Empty when it doesn't.
        let reason: String
        /// How the session was fitted to a time box, when one is in force and actually
        /// removed something. Kept out of `reason` because the two mean different things and
        /// are coloured differently: `reason` is about deficit and earns the oxide accent,
        /// this is a fact about the calendar and must not.
        var fitNote: String = ""
        /// True when exercises were substituted to cover a deficit.
        let isSwap: Bool
        /// True when this is an extra session offered on a day that is normally off.
        let isOptionalOffer: Bool

        var title: String { slot?.title ?? "Rest" }

        /// What a log row for this session should record, as opposed to what the template
        /// says. The two differ on an interrupted rest day: the slot is `Rest + Recovery`,
        /// which names no muscles and is not a resistance kind, while the session itself is
        /// a real strength session the engine built out of the deficit. A row written from
        /// the slot alone was neither `countsAsLoad` nor `countsAsTraining`, so a rest-day
        /// session that actually happened left the body map cold and the deficit unpaid.
        var logKind: String {
            guard let slot else { return "strength" }
            return slot.kind == "rest" && !exercises.isEmpty ? "strength" : slot.kind
        }

        /// Empty, not nil, is the case that mattered: the rest slot exists and declares no
        /// muscles, so `slot?.muscles ?? derived` never reached its fallback.
        var logMuscles: [String] {
            let declared = slot?.muscles ?? []
            guard declared.isEmpty else { return declared }
            return Array(Set(exercises.flatMap(\.muscles))).sorted()
        }
    }

    // MARK: - Deficits

    /// Exposures each muscle should have had by the start of `date`, from the template.
    /// Today is excluded: today has not happened yet, so it cannot be behind.
    /// `includingToday` is for the rotation only. Today's planned work is not yet *behind*, so
    /// the exercise-level rebuild leaves it out; but when choosing which session to run, today's
    /// own session is owed as much as a missed one. Leaving it out made every earlier session
    /// outscore it after a gap, and the template order then handed every return to Monday.
    static func expected(by date: Date, phase: Phase, includingToday: Bool = false) -> [String: Int] {
        let order = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let todayKey = PlanDates.dayKey(date)
        guard let todayIndex = order.firstIndex(of: todayKey) else { return [:] }
        var counts: [String: Int] = [:]
        for key in order[..<(includingToday ? todayIndex + 1 : todayIndex)] {
            guard let day = phase.day(String(key)) else { continue }
            for slot in day.slots where slot.creditsExposure {
                for muscle in slot.muscles { counts[muscle, default: 0] += 1 }
            }
        }
        return counts
    }

    /// muscle -> how many exposures behind the template we are, this week so far.
    static func deficits(
        for date: Date, phase: Phase, history: [TrainingRecord], includingToday: Bool = false
    ) -> [String: Int] {
        let weekStart = PlanDates.weekStart(date)
        var actual: [String: Int] = [:]
        for record in history where record.date >= weekStart && record.date < date {
            for muscle in Set(record.muscles) { actual[muscle, default: 0] += 1 }
        }
        var out: [String: Int] = [:]
        for (muscle, target) in expected(by: date, phase: phase, includingToday: includingToday) {
            let behind = target - (actual[muscle] ?? 0)
            if behind > 0 { out[muscle] = behind }
        }
        return out
    }

    /// Distinct days already trained hard this week.
    static func hardDays(in week: Date, history: [TrainingRecord]) -> Int {
        let weekStart = PlanDates.weekStart(week)
        let days = history
            .filter { $0.date >= weekStart }
            .map { Calendar.current.startOfDay(for: $0.date) }
        return Set(days).count
    }

    // MARK: - Session selection

    /// `recovery` is muscle name -> outstanding recovery debt, 0...1, as
    /// `MuscleHeat.debtByMuscle` computes it. Empty means "don't weigh recovery", which is
    /// what a caller with no body map passes. It never blocks a booked class — a booking
    /// stands regardless — but it now steers two things rather than one: which exercises
    /// get swapped in, and, through `Rotation`, *which session runs at all*.
    ///
    /// `completed` is the titles of movable sessions already finished this week. It is what
    /// makes the rotation a circle rather than a fixed order, and passing it empty is only
    /// correct at the start of a week: an empty set means every session is still owed.
    static func session(
        for date: Date,
        phase: Phase,
        exercises: [String: Exercise],
        history: [TrainingRecord],
        recovery: [String: Double] = [:],
        completed: Set<String> = [],
        advisedAgainst: Set<String> = [],
        timeBudget: Int? = nil,
        protected: Set<String> = [],
        chosen: String? = nil
    ) -> Session {
        let todayKey = PlanDates.dayKey(date)
        let slots = phase.day(todayKey)?.slots ?? []
        let deficit = deficits(for: date, phase: phase, history: history)
        let alreadyHard = hardDays(in: date, history: history)

        // The user picked a session for today. It wins over the rotation and over a booking:
        // the person standing in the gym knows what they are about to do. A title that is no
        // longer in the ring (another phase, a renamed session) falls through to the rotation.
        if let chosen, let candidate = Rotation.movable(in: phase).first(where: { $0.slot.title == chosen }) {
            return resolve(
                slot: candidate.slot, deficit: deficit, exercises: exercises,
                recovery: recovery, alreadyHard: alreadyHard, isOffer: false,
                prefix: "You picked \(candidate.dayKey)'s session for today.",
                advisedAgainst: advisedAgainst, timeBudget: timeBudget, protected: protected
            )
        }

        // A booking is at a clock time in a room, so it is the day's training whatever the
        // rotation would rather do. It resolves exactly as it always has.
        if let booked = slots.first(where: { $0.creditsExposure && !$0.isMovable }) {
            return resolve(
                slot: booked, deficit: deficit, exercises: exercises,
                recovery: recovery, alreadyHard: alreadyHard, isOffer: false, prefix: "",
                advisedAgainst: advisedAgainst, timeBudget: timeBudget, protected: protected
            )
        }

        let pick = Rotation.pick(
            phase: phase, exercises: exercises, completed: completed,
            deficit: deficits(for: date, phase: phase, history: history, includingToday: true),
            recovery: recovery, todayKey: todayKey
        )

        // The day plans a movable session. The rotation may hand back that same session, or
        // an earlier one that was missed and whose muscles are now the more recovered.
        if let planned = slots.first(where: { $0.creditsExposure && $0.isMovable }) {
            guard let pick else {
                return Session(
                    slot: planned, exercises: [],
                    reason: Rotation.restingReason(phase: phase, exercises: exercises, completed: completed),
                    isSwap: false, isOptionalOffer: true
                )
            }
            return resolve(
                slot: pick.slot, deficit: deficit, exercises: exercises,
                recovery: recovery, alreadyHard: alreadyHard, isOffer: false,
                prefix: pick.reason, advisedAgainst: advisedAgainst,
                timeBudget: timeBudget, protected: protected
            )
        }

        return restDay(
            slots: slots,
            pick: pick,
            deficit: deficit,
            exercises: exercises,
            alreadyHard: alreadyHard,
            recovery: recovery,
            advisedAgainst: advisedAgainst,
            timeBudget: timeBudget,
            protected: protected
        )
    }

    /// Turn a chosen slot into a session: keep it as planned, or rebuild its working sets
    /// around what's behind. `prefix` is the rotation's account of why this session, which
    /// sits in front of any exercise-level swap note.
    private static func resolve(
        slot: Slot,
        deficit: [String: Int],
        exercises: [String: Exercise],
        recovery: [String: Double],
        alreadyHard: Int,
        isOffer: Bool,
        prefix: String,
        advisedAgainst: Set<String>,
        timeBudget: Int? = nil,
        protected: Set<String> = []
    ) -> Session {
        if alreadyHard >= hardDayCap {
            return Session(
                slot: slot,
                exercises: [],
                // swiftlint:disable:next line_length - user-facing copy; breaking the sentence to fit a column limit makes it harder to edit
                reason: "\(alreadyHard) hard days already this week. Keep today light — recovery is where the muscle gets built.",
                isSwap: false,
                isOptionalOffer: true
            )
        }

        let planned = slot.exerciseIds.compactMap { exercises[$0] }
        func joined(_ tail: String) -> String {
            [prefix, tail].filter { !$0.isEmpty }.joined(separator: " ")
        }

        // A booked class can't be rewritten, so it stands even when something is behind.
        guard slot.logsSets else {
            // swiftlint:disable:next line_length - user-facing copy; breaking the sentence to fit a column limit makes it harder to edit
            let note = deficit.isEmpty ? "" : "Behind on \(behindList(deficit)) — the next open strength slot will pick it up."
            return Session(
                slot: slot, exercises: planned, reason: joined(note),
                isSwap: false, isOptionalOffer: isOffer
            )
        }

        // A time box has to rebuild even when nothing is behind: a thirty-minute day with a
        // clean week would otherwise still list all eight planned exercises, which is the
        // exact failure this feature exists to prevent.
        guard !deficit.isEmpty || timeBudget != nil else {
            return Session(
                slot: slot, exercises: planned, reason: joined(""),
                isSwap: false, isOptionalOffer: isOffer
            )
        }

        let rebuilt = rebuild(
            keeping: planned, deficit: deficit, exercises: exercises, recovery: recovery,
            advisedAgainst: advisedAgainst, timeBudget: timeBudget, protected: protected
        )
        guard rebuilt != planned else {
            return Session(
                slot: slot, exercises: planned, reason: joined(""),
                isSwap: false, isOptionalOffer: isOffer
            )
        }
        let added = rebuilt.filter { new in !planned.contains(where: { $0.id == new.id }) }
        let patterns = orderedUnique(added.map(\.pattern)).joined(separator: " + ")
        // This branch is also reached for a rebuild that only *trims* — a planned exercise
        // whose muscles are already covered is dropped and nothing replaces it — and saying
        // "Swapped in" there produced a sentence with two holes in it: the pattern list and
        // the behind list are both empty. Rare before time-boxing, routine after it.
        let swapNote = added.isEmpty
            ? ""
            : "Swapped in \(patterns): \(behindList(deficit)) behind this week."
                + restingNote(deficit: deficit, recovery: recovery)
        return Session(
            slot: slot,
            exercises: rebuilt,
            reason: joined(swapNote),
            fitNote: fitNote(timeBudget, planned.count, rebuilt.count),
            isSwap: !added.isEmpty,
            isOptionalOffer: isOffer
        )
    }

    /// A day the template gives no training slot: a rest day, or a mobility-only day.
    ///
    /// A mobility day is where a rolled session most wants to land — the day is light and
    /// something is still owed — so a pick is offered there whenever one is ready. A `rest`
    /// day keeps its guard: rest is only interrupted for something meaningfully behind,
    /// because no rest plus a dose the muscle can't use is the worst of both.
    private static func restDay(
        slots: [Slot],
        pick: Rotation.Pick?,
        deficit: [String: Int],
        exercises: [String: Exercise],
        alreadyHard: Int,
        recovery: [String: Double],
        advisedAgainst: Set<String>,
        timeBudget: Int? = nil,
        protected: Set<String> = []
    ) -> Session {
        let worst = deficit.values.max() ?? 0
        let slot = slots.first
        let isRestDay = slots.contains { $0.kind == "rest" } || slots.isEmpty

        guard alreadyHard < hardDayCap else {
            return Session(slot: slot, exercises: [], reason: "", isSwap: false, isOptionalOffer: false)
        }

        // The rotation has something ready and today is light rather than a declared rest
        // day: offer the pending session itself, which is the work that is actually owed.
        if let pick, !isRestDay {
            return resolve(
                slot: pick.slot.asOptionalOffer(), deficit: deficit, exercises: exercises,
                recovery: recovery, alreadyHard: alreadyHard, isOffer: true,
                prefix: pick.reason.isEmpty ? "Not planned for today, but it's what's owed." : pick.reason,
                advisedAgainst: advisedAgainst, timeBudget: timeBudget, protected: protected
            )
        }

        guard worst >= restDayInterruptThreshold else {
            return Session(slot: slot, exercises: [], reason: "", isSwap: false, isOptionalOffer: false)
        }

        // Interrupting a rest day to train something that is still recovering is the worst
        // of both: no rest, and a dose the muscle can't use. Only offer when at least one
        // muscle that is behind has actually recovered.
        let recovered = deficit.keys.filter { (recovery[$0] ?? 0) < restingThreshold }
        guard !recovered.isEmpty else {
            return Session(
                slot: slot,
                exercises: [],
                reason: "\(behindList(deficit)) are behind, but still recovering. Rest is the work today.",
                isSwap: false,
                isOptionalOffer: false
            )
        }

        // A ready rotation pick is a better answer than an invented exercise list, because
        // it is a session the plan actually contains, warm-up and cool-down included.
        if let pick {
            return resolve(
                slot: pick.slot.asOptionalOffer(), deficit: deficit, exercises: exercises,
                recovery: recovery, alreadyHard: alreadyHard, isOffer: true,
                prefix: "Optional: \(behindList(deficit)) are \(worst) sessions behind.",
                advisedAgainst: advisedAgainst, timeBudget: timeBudget, protected: protected
            )
        }

        let offered = rebuild(
            keeping: [], deficit: deficit, exercises: exercises, recovery: recovery,
            advisedAgainst: advisedAgainst, timeBudget: timeBudget, protected: protected
        )
        return Session(
            slot: slot,
            exercises: offered,
            reason: "Optional: \(behindList(deficit)) are \(worst) sessions behind. Do this only if you feel fresh."
                + restingNote(deficit: deficit, recovery: recovery),
            isSwap: false,
            isOptionalOffer: true
        )
    }

    // MARK: - Rebuilding

    /// Greedily choose exercises that cover the largest deficits, keeping any planned
    /// exercise that already helps.
    ///
    /// `recovery` discounts a muscle's deficit by how much of its window is still
    /// outstanding, so of two exercises covering equal deficits the one hitting the
    /// recovered muscle wins. It discounts rather than excludes on purpose: a muscle three
    /// exposures behind and half-recovered should still beat one that is neither.
    static func rebuild(
        keeping planned: [Exercise],
        deficit: [String: Int],
        exercises: [String: Exercise],
        recovery: [String: Double] = [:],
        advisedAgainst: Set<String> = [],
        timeBudget: Int? = nil,
        protected: Set<String> = []
    ) -> [Exercise] {
        var remaining = deficit
        var chosen: [Exercise] = []
        let boxed = timeBudget != nil

        // Keep planned exercises that hit something we're behind on, plus prehab work, which
        // is there for a reason (rehab, injury history) and should never be dropped, plus any
        // movement a phase benchmark is chasing. The last two are floors, not scores: a time
        // box may not substitute away a cuff isolation or the RDL however tight it gets.
        for exercise in planned
            where score(exercise, remaining, recovery, advisedAgainst, boxed) > 0
                || !exercise.prehabFor.isEmpty
                || protected.contains(exercise.id) {
            chosen.append(exercise)
            consume(exercise, &remaining)
        }

        let target = timeBudget.map(TimeBox.exerciseCount(forMinutes:))
            ?? min(maxExercises, max(minExercises, planned.count))
        let pool = exercises.values
            .filter { $0.plannable && $0.pattern != "cardio" && $0.pattern != "mobility" }
            .sorted { $0.id < $1.id }   // deterministic ordering for equal scores

        while chosen.count < target {
            let candidates = pool.filter { candidate in !chosen.contains { $0.id == candidate.id } }
            guard let best = candidates.max(by: {
                score($0, remaining, recovery, advisedAgainst, boxed)
                    < score($1, remaining, recovery, advisedAgainst, boxed)
            }) else { break }
            if score(best, remaining, recovery, advisedAgainst, boxed) <= 0 && !chosen.isEmpty { break }
            chosen.append(best)
            consume(best, &remaining)
        }

        // Fall back to the planned session rather than returning something threadbare.
        return chosen.isEmpty ? planned : chosen
    }

    /// A muscle's worth to today's session: how far behind it is, discounted by how much
    /// recovery it still owes. A fully-rested muscle counts its whole deficit; one loaded
    /// an hour ago counts almost none of it.
    private static func score(
        _ exercise: Exercise,
        _ remaining: [String: Int],
        _ recovery: [String: Double],
        _ advisedAgainst: Set<String> = [],
        _ timeBoxed: Bool = false
    ) -> Double {
        let base = exercise.muscles.reduce(0.0) { total, muscle in
            let behind = Double(remaining[muscle] ?? 0)
            return total + behind * (1 - (recovery[muscle] ?? 0))
        }
        // Muscles trained for free — covered, but not in the remaining deficit. Worth
        // noticing only when minutes are the binding constraint.
        //
        // `base > 0` is load-bearing, not a guard against nothing. The bonus breaks ties
        // between exercises that both pay down the deficit; without this condition it would
        // hand a positive score to an exercise that addresses none of it, which makes
        // `score > 0` always true under a box and quietly disables both the keep-rule's trim
        // and the loop's early exit. A tie-breaker must not create value from nothing.
        let free = timeBoxed && base > 0
            ? coverageBonus * Double(exercise.muscles.filter { remaining[$0] == nil }.count)
            : 0
        let total = base + free
        return advisedAgainst.contains(exercise.id) ? total * advisoryDiscount : total
    }

    private static func consume(_ exercise: Exercise, _ remaining: inout [String: Int]) {
        for muscle in exercise.muscles where remaining[muscle] != nil {
            remaining[muscle]! -= 1
            if remaining[muscle]! <= 0 { remaining[muscle] = nil }
        }
    }

    // MARK: - Wording

    /// Names the muscles that are behind but were passed over because they are still
    /// recovering, so the reason line says why the obvious swap didn't happen. Empty when
    /// nothing was held back, so it appends to any sentence safely.
    static func restingNote(deficit: [String: Int], recovery: [String: Double]) -> String {
        let resting = deficit.keys
            .filter { (recovery[$0] ?? 0) >= restingThreshold }
            .sorted()
        guard !resting.isEmpty else { return "" }
        let names = resting.prefix(3)
            .map { $0.replacingOccurrences(of: "_", with: " ") }
            .joined(separator: ", ")
        return " Left \(names) alone — still recovering."
    }

    /// Says the session was fitted to a time box, but only when the box actually removed
    /// something. A sixty-minute box on a five-exercise session says nothing, because
    /// nothing happened.
    static func fitNote(_ timeBudget: Int?, _ plannedCount: Int, _ builtCount: Int) -> String {
        guard let timeBudget, builtCount < plannedCount else { return "" }
        return "Fitted to \(timeBudget) min — trimmed to \(builtCount)."
    }

    /// The three worst-hit muscles, most behind first, in readable form.
    static func behindList(_ deficit: [String: Int]) -> String {
        deficit
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(3)
            .map { $0.key.replacingOccurrences(of: "_", with: " ") }
            .joined(separator: ", ")
    }

    private static func orderedUnique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}
