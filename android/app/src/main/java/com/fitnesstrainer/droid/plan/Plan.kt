package com.fitnesstrainer.droid.plan

import com.fitnesstrainer.droid.engine.BodyComposition
import com.fitnesstrainer.droid.engine.EnergyTarget
import com.fitnesstrainer.droid.engine.WeeklyQuota
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.LocalDate

/**
 * The wire shape of `plan.json`, written by `poetry run plan export --target android`.
 *
 * The app never writes plan data — the YAML catalog owns intent, the phone owns logs.
 * Every field carries a default so a plan written by an older or newer exporter still
 * decodes; the decoder is configured with `ignoreUnknownKeys`, so adding a key on the
 * Python side is never a breaking change here.
 */
@Serializable
data class Plan(
    val schemaVersion: Int = 0,
    val generated: String = "",
    val phases: List<Phase> = emptyList(),
    val exercises: List<Exercise> = emptyList(),
    val equipment: List<Equipment> = emptyList(),
    val classes: List<StudioClass> = emptyList(),
    val supplements: List<Supplement> = emptyList(),
    val nutrition: Nutrition = Nutrition(),
    val dayShape: DayShape = DayShape(),
    val body: Body = Body(),
    val recovery: List<Modality> = emptyList(),
    val progressionPatterns: List<ProgressionPattern> = emptyList(),
    /**
     * Library sections in the order the catalog declares them.
     *
     * **Never sort this.** The order is authored and clinical — e.g. quadriceps work first in a
     * knee rehab block, preparation last — and it is not the alphabetical one. Empty means a
     * plan exported before schemaVersion 9, where the library falls back to grouping by [Exercise.pattern].
     */
    val groups: List<ExerciseGroup> = emptyList(),
    val monthly: Monthly = Monthly(),
    val metrics: Metrics = Metrics(),
) {
    val exercisesById: Map<String, Exercise> get() = exercises.associateBy { it.id }

    /**
     * Every movement a benchmark names, as a keep-floor for [AdaptiveEngine.rebuild] when a
     * time box trims the session.
     *
     * A floor rather than a score weight on purpose: a weight large enough to guarantee the
     * step-down survives a twenty-minute box would also distort the ranking of everything
     * else. Membership does not participate in ranking at all.
     */
    val protectedExerciseIds: Set<String>
        get() = metrics.benchmarks.flatMap { it.exerciseIds }.toSet()

    /**
     * Baseline and benchmarks.
     *
     * The exporter has always written this block; until FT-016 the decoder dropped it via
     * `ignoreUnknownKeys`, because nothing on this side read it. [Benchmark.exerciseIds] is
     * the first thing that does.
     *
     * Mirrors `Metrics` in the iOS app's `Model/Plan.swift`.
     */
    @Serializable
    data class Metrics(
        val baseline: Map<String, String> = emptyMap(),
        val benchmarks: List<Benchmark> = emptyList(),
        val scans: List<Scan> = emptyList(),
        val rmr: Rmr? = null,
        /**
         * Per-person body-composition constants. Null for a catalog with no scans behind them,
         * and null is what makes [BodyComposition] return no estimate rather than zeros.
         */
        val calibration: Calibration? = null,
    ) {
        @Serializable
        data class Benchmark(
            val name: String = "",
            val target: String = "",
            /**
             * The catalog movements this benchmark is chasing. [name] says which movement to a
             * reader; this says it to the engine. Empty for a benchmark no single movement
             * trains — a dynamometer reading, a blood marker, body weight.
             */
            val exerciseIds: List<String> = emptyList(),
        )
    }

    /** One section of the exercise library: a header and what sits under it. */
    data class LibrarySection(val title: String, val exercises: List<Exercise>)

    /**
     * The library, in the order [groups] declares — never alphabetical, and never sorted
     * here. Exercises keep catalog order within a section, because the file is authored
     * easy-to-hard within a block and sorting would throw that away.
     *
     * Falls back to grouping by [Exercise.pattern] for a plan exported before schemaVersion
     * 9. That fallback sorts, because `pattern` has no authored order to preserve. A group
     * declared but empty is dropped rather than rendering a bare header.
     */
    val librarySections: List<LibrarySection>
        get() {
            if (groups.isEmpty()) {
                return exercises.groupBy { it.pattern.orEmpty() }
                    .toSortedMap()
                    .map { (pattern, members) -> LibrarySection(pattern, members) }
            }
            val byGroup = exercises.groupBy { it.group }
            return groups.mapNotNull { group ->
                byGroup[group.id]?.takeIf { it.isNotEmpty() }
                    ?.let { LibrarySection(group.label, it) }
            }
        }

    val progressionPatternsById: Map<String, ProgressionPattern>
        get() = progressionPatterns.associateBy { it.id }

    val recoveryById: Map<String, Modality> get() = recovery.associateBy { it.id }

    /** The phase covering [isoDate], or the last one that has started. */
    fun phase(isoDate: String): Phase? =
        phases.lastOrNull { it.startsOn.isNotEmpty() && it.startsOn <= isoDate } ?: phases.firstOrNull()

    /**
     * Supplements due on a date, minus the ones whose preconditions don't hold.
     *
     * Training-day and workout-bound supplements are dropped on non-training days — all three
     * workout slots, since a rest day has no post-workout for the whey to follow and `day.yaml`
     * anchors those events to the session, so they would otherwise be listed as due and never
     * placed. Standby items are never due.
     *
     * @param tickDays which days each supplement was actually taken, so a weekly quota can be
     *   spread and caught up. Pass an empty map to ignore quotas — the plan's shape rather than
     *   today's obligations.
     * @param training overrides the weekday template's answer to "is today a training day". A
     *   session rolled onto a light day makes it one, and the pre- and post-workout doses hang off
     *   a session existing rather than off the weekday. Null means read the template, which is what
     *   a caller with no log rows can do.
     *
     * Mirrors `PlanStore.supplements(on:tickDays:training:)`.
     */
    fun supplementsDue(
        date: LocalDate,
        tickDays: Map<String, Set<String>> = emptyMap(),
        training: Boolean? = null,
    ): List<Supplement> {
        val templateSlots = phase(PlanDates.key(date))?.day(PlanDates.dayKey(date))?.slots.orEmpty()
        val isTrainingDay = training ?: templateSlots.any { it.creditsExposure }
        return supplements.filter { supplement ->
            if (supplement.standby) return@filter false
            if (supplement.frequency == "training_days" && !isTrainingDay) return@filter false
            if (supplement.daySlot in WORKOUT_SLOTS && !isTrainingDay) return@filter false
            // `perWeek` is nullable here and non-optional on iOS; absent means no quota at all.
            val perWeek = supplement.perWeek ?: 0
            if (perWeek <= 0 || tickDays.isEmpty()) return@filter true
            WeeklyQuota.status(perWeek, date, tickDays[supplement.id].orEmpty()).due
        }
    }

    /**
     * Today's macro targets: [EnergyTarget] when the catalog has a measured RMR, the flat
     * catalog value otherwise. `readings` is whatever the caller's Room `Flow` already holds —
     * `Plan` never touches Room itself. Mirrors `PlanStore.targets(readings:sessionKinds:on:)`
     * in ios's `Model/PlanStore.swift`.
     *
     * The lean figure that scales the RMR comes from [BodyComposition] — the newest DEXA scan
     * projected forward at the catalog's measured lean drift — or from nothing at all. It must
     * never come from a raw scale reading: the several-point error this whole feature exists to
     * correct would ride straight into the calorie target. That invariant is why this reads the
     * projection and not the reading; what changed with the second DEXA is only that the scan
     * is now carried forward instead of frozen at its own date.
     *
     * Null means no scaling: [EnergyTarget] falls back to `rmr.leanLbAtTest`. That is the
     * permanent state of a catalog whose `metrics.yaml` ships `scans: []` and authors no
     * `calibration:` — there is nothing to project and nothing to project it at — and it is
     * what keeps the rest-day target steady rather than jumping by a few hundred kcal the first
     * morning a reading is logged.
     *
     * [today] has no default: reading `LocalDate.now()` here would be exactly the ambient clock
     * every date rule in this repo keeps out of the plan and the engine.
     */
    fun targets(
        readings: List<ScaleReading>,
        sessionKinds: List<String>,
        phase: Phase?,
        today: LocalDate,
    ): NutritionTargets {
        // Mirrors EnergyTarget's own `guard let rmr else { return fallback }`: bailing here
        // too means `rmr` is non-null for the rest of this function and `bodyweightLb`'s
        // fallback below needs no placeholder literal — the type system carries the guarantee
        // instead of a magic number standing in for one.
        val rmr = metrics.rmr ?: return nutrition.targets
        val latest = readings.maxByOrNull { it.date }
        // Deliberately the lean *projection* and not the full estimate: a morning with nothing
        // weighed still has a lean figure, and making the calorie target depend on whether a
        // reading was logged would be a new way for the scale to move it.
        val projection = BodyComposition.projectedLean(metrics.scans, metrics.calibration, today)

        return EnergyTarget.targets(
            EnergyTarget.Inputs(
                rmr = rmr,
                currentLeanLb = projection?.leanLb,
                sessionKindsToday = sessionKinds,
                deficitKcal = phase?.deficitKcal ?: 0,
                bodyweightLb = latest?.weightLb ?: rmr.weightLbAtTest,
                fallback = nutrition.targets,
            ),
        )
    }
}

/**
 * A scale reading, reduced to what [Plan.targets] needs from it. Mirrors ios's `ScaleReading`
 * SwiftData `@Model` — screens convert their own Room rows into this rather than `Plan`
 * depending on Room.
 */
data class ScaleReading(val date: Instant, val weightLb: Double, val bodyFatPct: Double)

/**
 * The `day_slot` values that hang off a session existing rather than off the clock.
 *
 * A file-level constant rather than a companion on [Plan]: the serializer generates its own
 * companion, and a hand-written private one collides with it.
 */
private val WORKOUT_SLOTS = setOf("pre_workout", "around_training", "post_workout")

/** A DEXA (or equivalent) body-composition scan. Mirrors `Scan` in ios's `Model/Plan.swift`. */
@Serializable
data class Scan(
    val date: String,
    val method: String,
    val weightLb: Double,
    val fatLb: Double,
    val leanBmcLb: Double,
    val fatPct: Double,
    val vatG: Int = 0,
    val bmdTotal: Double = 0.0,
    val bmdTScore: Double = 0.0,
)

/**
 * The per-person constants [BodyComposition] runs on. Mirrors `Calibration` in ios's
 * `Model/Plan.swift`.
 *
 * Both are derived from this person's own paired DEXA/scale mornings. They never cross between
 * catalogs. A catalog that ships `scans: []` has none, because there is nothing to derive them
 * from.
 */
@Serializable
data class Calibration(
    /** Subtract from a raw scale weight. */
    val weightBiasLb: Double,
    /** Lean/BMC gained per day, projecting the newest scan forward. */
    val leanDriftLbPerDay: Double,
)

/** A measured resting metabolic rate. Mirrors `Rmr` in ios's `Model/Plan.swift`. */
@Serializable
data class Rmr(
    val kcal: Int,
    val date: String,
    val method: String,
    val weightLbAtTest: Double,
    val leanLbAtTest: Double,
    val nonExerciseFactor: Double,
)

@Serializable
data class Phase(
    val id: String = "",
    val name: String = "",
    val `when`: String = "",
    val startsOn: String = "",
    val gymOpen: Boolean = false,
    val rooms: List<String> = emptyList(),
    val summary: String = "",
    val week: List<DayTemplate> = emptyList(),
    val muscleTargets: Map<String, Int> = emptyMap(),
    /**
     * Daily calorie deficit target for this phase, in kcal. `EnergyTarget` subtracts this
     * from computed maintenance. Mirrors `Phase.deficitKcal` in ios's `Model/Plan.swift`.
     */
    val deficitKcal: Int = 0,
) {
    /** The template's day for "Mon" … "Sun", or null when the phase names no such day. */
    fun day(key: String): DayTemplate? = week.firstOrNull { it.day.equals(key, ignoreCase = true) }
}

@Serializable
data class DayTemplate(
    val day: String = "",
    val slots: List<Slot> = emptyList(),
)

@Serializable
data class Slot(
    val kind: String = "",
    val title: String = "",
    val timeOfDay: String? = null,
    val time: String? = null,
    /** One line, as the exporter writes it — a comma-joined list, not a JSON array. */
    val detail: String = "",
    val optional: Boolean = false,
    val muscles: List<String> = emptyList(),
    val exerciseIds: List<String> = emptyList(),
    val warmupIds: List<String> = emptyList(),
    val cooldownIds: List<String> = emptyList(),
    /** Whether finishing this slot credits a weekly exposure. Wire key is historical. */
    val countsAsTraining: Boolean = false,
    val ref: String? = null,
    /**
     * How the movements group, when a clinician prescribed them in circuits. Empty for most
     * of the catalog, which is a plain ordered list.
     *
     * A *view* over [exerciseIds] rather than a second copy of them — the exporter refuses a
     * circuit naming an id the slot doesn't contain, so nothing here can introduce a movement
     * that credits nothing. A movement in no circuit is fine and stays an ungrouped row.
     */
    val circuits: List<Circuit> = emptyList(),
) {
    /** A booked class has a clock time and never moves; everything else floats. */
    val isBooked: Boolean get() = time != null

    /**
     * A session where individual sets get logged, as opposed to a booked class that is simply
     * marked done.
     *
     * This is what `AdaptiveEngine` checks before rewriting a slot's working sets: a class runs
     * whatever the studio decided and cannot be rebuilt around a deficit.
     */
    val logsSets: Boolean get() = exerciseIds.isNotEmpty()

    /**
     * Whether finishing this slot credits a weekly exposure. The wire key stays
     * [countsAsTraining] because `plan.json`'s schemaVersion is pinned to it — but this is a
     * question about a *planned slot*, not the same predicate as `SessionLog.countsAsTraining`,
     * which asks whether a logged row paid down the deficit.
     */
    val creditsExposure: Boolean get() = countsAsTraining

    /**
     * Whether this session can move off the day the template files it under.
     *
     * Two conditions, not one. A `time:` is a booking at a clock time, and rolling it forward
     * would offer a class that cannot be attended. `kind == "class"` is the belt to that brace:
     * a class that lost its time to a catalog edit must not silently become rollable.
     */
    val isMovable: Boolean get() = time.isNullOrEmpty() && kind != "class"

    /**
     * The muscles this slot would put load through. [muscles] is what the export writes and it
     * is populated for every catalog slot, strength ones included. The fallback is here so a
     * hand-built slot in a test is not silently worth zero to `Rotation.score`.
     */
    fun trainedMuscles(exercises: Map<String, Exercise>): List<String> {
        if (muscles.isNotEmpty()) return muscles
        return exerciseIds.mapNotNull { exercises[it] }.flatMap { it.muscles }.distinct().sorted()
    }

    /**
     * This slot as an offer rather than an obligation. A session rolled onto a day that didn't
     * plan it is never mandatory — the day already has its own shape.
     */
    fun asOptionalOffer(): Slot = copy(optional = true)

    /**
     * `detail` is a comma-joined String on the wire — never a JSON array — and for a strength
     * slot its tokens are exercise ids. This turns them into catalog entries, in the order
     * written, skipping anything that doesn't resolve.
     *
     * An unresolved token is not an error: a `kind: rest` slot's detail is prose ("Walk,
     * stretch, sleep in"), so this returns empty for those and the caller shows the prose
     * instead. Same rule as the body map's — an unknown id contributes nothing, and must not
     * be mistaken for something that resolved to nothing.
     */
    fun resolvedExercises(byId: Map<String, Exercise>): List<Exercise> =
        detail.split(',').mapNotNull { byId[it.trim()] }
}

/**
 * One section of the exercise library, in the order `exercise_groups.yaml` declares it.
 *
 * A third axis, display only. [Exercise.pattern] decides what the adaptive engine may swap in
 * and is matched by hardcoded string here and in the Swift twin; [Exercise.progressionPattern]
 * decides how a ladder advances. This decides only which header a movement is listed under, so
 * a wrong value can mis-sort a list and can never change a session.
 */
@Serializable
data class ExerciseGroup(
    val id: String = "",
    /** What the section header reads — "Rotator cuff — isometric to loaded", not `cuff_rehab`. */
    val label: String = "",
)

/**
 * One reason a movement might be wrong *today*, with the sentence that says so.
 *
 * The live counterpart to [Exercise.caution], which is permanent. [kind] names a condition from
 * the closed set the Python loader validates; [say] is authored prose, never generated.
 * Evaluated by `ExerciseAdvisory`, which returns reasons and deliberately never a verdict.
 *
 * The wire key is `when`, which is a Kotlin soft keyword — hence [SerialName] and a Kotlin-side
 * name of [kind] rather than backticks at every call site.
 *
 * Mirrors `Advisory` in the iOS app's `Model/Plan.swift`.
 */
@Serializable
data class Advisory(
    @SerialName("when") val kind: String = "",
    val say: String = "",
    /**
     * `muscle_hot`: recovery debt at or above this on any muscle the exercise names. Read
     * against the engine's clamped debt, not the body map's graded value.
     */
    val threshold: Double = 0.5,
    /** `pain_recent`: `none` | `mild` | `sharp`. */
    val severity: String = "mild",
    /** `pain_recent`: how far back a pain row still counts. */
    val withinDays: Int = 7,
    /** `phase_in`: the phase ids this fires in. */
    val phases: List<String> = emptyList(),
)

@Serializable
data class Exercise(
    val id: String = "",
    val name: String = "",
    val muscles: List<String> = emptyList(),
    val pattern: String? = null,
    /**
     * Which library section this is filed under, naming an [ExerciseGroup]. Display only —
     * nothing in the engine reads it.
     */
    val group: String = "",
    /**
     * Whether anything may schedule or select this movement, as opposed to the user choosing it.
     *
     * False is the general gym work — hack squat, the stepper, and movements the catalog excludes
     * that are present so their exclusion is visible. [AdaptiveEngine] skips it and no schedule
     * slot may name it (the exporter enforces that), while the library lists it and a logged
     * set counts exactly as any other: deficit and heat read the log, not the plan.
     *
     * A pin is the user choosing that something recurs, which is a different thing from the
     * engine prescribing it — do not fold this flag into that path.
     */
    val plannable: Boolean = true,
    /**
     * Prose shown wherever this is listed: a clinician's exclusion, or a constraint an injured
     * joint imposes. Authored, not computed — the live version is FT-022.
     */
    val caution: String = "",
    /**
     * Day-by-day constraints, computed against `ExerciseAdvisory.DaySignals`. Empty for almost
     * everything, and never a replacement for [caution]: one expires tomorrow, the other does
     * not.
     */
    val advisories: List<Advisory> = emptyList(),
    val gym: String? = null,
    val home: String? = null,
    val prehabFor: List<String> = emptyList(),
    val homeEquipment: List<String> = emptyList(),
    val notes: String? = null,
    /** `weight` | `band` | `bodyweight` — what the gym variant is loaded with. */
    val loadGym: String = "weight",
    /** `weight` | `band` | `bodyweight` — what the home variant is loaded with. */
    val loadHome: String = "weight",
    /**
     * Which [ProgressionPattern] decides when this moves a rung. Empty means it doesn't
     * participate.
     *
     * **Not [pattern].** That one is coarse and already load-bearing — `AdaptiveEngine.rebuild`
     * reads it to keep cardio and mobility out of the swap-in pool — and it cannot express
     * what progression needs: `quad_isometric` and the band rotations both carry
     * `pattern: prehab`, but a held isometric has no rep count to progress on.
     */
    val progressionPattern: String = "",
    /**
     * Rungs, easy to hard, including this exercise's own id.
     *
     * The exercise need not be index 0 of its own ladder — `step_down` sits in the middle of
     * its three, because a year of supervised lifting means the working version is tested in
     * week one rather than earned. Empty means no ladder.
     */
    val ladder: List<String> = emptyList(),
    /**
     * Times a day this movement was *prescribed*, or 0 when nothing prescribed one.
     *
     * A frequency and deliberately not a set/rep scheme: those stay prose in [gym] and [home]
     * because nothing should parse them. "Most days" is a dose the weekly template cannot
     * express, and some rehab work is prescribed daily.
     */
    val perDay: Int = 0,
    /** Times a week it was prescribed, or 0 for "whatever the week's template gives it". */
    val perWeek: Int = 0,
) {
    /**
     * What a set of this exercise is measured in, right now.
     *
     * Takes the location rather than reading a single field, because for most of the catalog
     * the answer genuinely differs between the two: an RDL is a dumbbell in the gym and a band
     * at home, and so are the row, the hip thrust and the external rotation. Asking the
     * exercise alone would offer a kilogram stepper for a band and record a number in units
     * the movement does not use.
     */
    fun loadType(gymOpen: Boolean): LoadType =
        LoadType.of(if (gymOpen) loadGym else loadHome)

    /**
     * The one line to show for this movement, chosen by where the user is training. Mirrors the
     * iOS `Exercise.instructions(gymOpen:)` exactly.
     *
     * Falls back to the other variant rather than showing nothing: an exercise with only a
     * `gym:` line is still doable information when the switch says home, and a blank card is
     * strictly worse than a slightly wrong one.
     */
    fun instructions(gymOpen: Boolean): String? =
        (if (gymOpen) gym ?: home else home ?: gym)?.takeIf { it.isNotBlank() }

    /**
     * The prescribed dose as one short line — "3x/wk", "1x/day · 3x/wk" — or null when nothing
     * prescribed one.
     *
     * Shown beside the movement rather than folded into its instructions because it answers a
     * different question: the instruction says how to do a set, this says how often the person
     * who prescribed it wanted the movement done.
     */
    fun prescribedDose(): String? {
        val parts =
            buildList {
                if (perDay > 0) add("${perDay}x/day")
                if (perWeek > 0) add("${perWeek}x/wk")
            }
        return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
    }
}

/**
 * A named group of a slot's movements, run together.
 *
 * Which movements go back to back is part of a prescription — three circuits of three is not the
 * same session as nine movements in a row — so the grouping travels with the plan rather than
 * being flattened away by the exporter.
 */
@Serializable
data class Circuit(
    val name: String = "",
    val exerciseIds: List<String> = emptyList(),
    /** How many times through, or 0 when the set/rep prose on each movement says it. */
    val rounds: Int = 0,
    val note: String = "",
)

/**
 * Shared advance/regress thresholds for a group of exercises, keyed by
 * [Exercise.progressionPattern].
 *
 * Authored per movement pattern rather than per exercise so the criteria stay one line each
 * instead of a block per entry — and so the medical nuance lives somewhere reviewable: a
 * catalog can make e.g. `hinge` or `press` stricter than the rest when a back or shoulder
 * condition calls for it.
 */
@Serializable
data class ProgressionPattern(
    val id: String = "",
    /** Sessions at or above target before an advance is proposed. */
    val advanceSessions: Int = 3,
    /**
     * Reps a logged set must reach to count toward [advanceSessions].
     *
     * Null for isometric holds: `SetLog` stores reps and weight but never a duration, so a
     * 45 s wall sit has no number to compare against and claiming one would invent a
     * threshold nothing measures.
     */
    val advanceMinReps: Int? = null,
    /** `none` | `mild` | `sharp` — pain worse than this blocks an advance. */
    val advanceMaxPain: String = "mild",
    /** Sessions logged below [advanceMinReps] before a regress is proposed. Null to disable. */
    val regressMissedSessions: Int? = null,
    /** Sessions carrying pain worse than [advanceMaxPain] before a regress is proposed. */
    val regressPainfulSessions: Int = 1,
)

@Serializable
data class Equipment(val id: String = "", val name: String = "")

@Serializable
data class StudioClass(
    val id: String = "",
    val name: String = "",
    val room: String = "",
    val kind: String = "",
    val muscles: List<String> = emptyList(),
    val note: String? = null,
)

@Serializable
data class Supplement(
    val id: String = "",
    val name: String = "",
    val dose: String = "",
    val timing: String = "",
    val solubility: String? = null,
    val withFood: Boolean = false,
    val frequency: String = "daily",
    val perWeek: Int? = null,
    val daySlot: String? = null,
    val rationale: String = "",
    val owned: Boolean = false,
    val standby: Boolean = false,
    /**
     * Whether this can be taken away from home.
     *
     * Read only when a late wake pushes a dose past the moment the user has to leave: portable means
     * "pack it and take it later", the rest is skipped. Defaults true because most pills travel
     * — it is the fridge-and-blender exceptions that have to say so.
     */
    val portable: Boolean = true,
    val provides: Map<String, Double> = emptyMap(),
)

@Serializable
data class Nutrition(
    val targets: NutritionTargets = NutritionTargets(),
    val micronutrients: List<Micronutrient> = emptyList(),
    val templates: List<Meal> = emptyList(),
    val week: Map<String, List<Meal>> = emptyMap(),
    /**
     * Meals to reach for when the planned one doesn't appeal.
     *
     * Nothing schedules these — they credit nothing and displace nothing until one is chosen.
     * Curated rather than looked up: the macros are written in the catalog, so choosing one
     * needs no network, no API key and no daily allowance. The photo estimator remains the
     * tool for food that *wasn't* planned; this is the opposite case.
     */
    val alternates: List<Meal> = emptyList(),
    /**
     * Substitutions and exclusions, grouped by heading — including `allergies`, which is the
     * only place the hard exclusions are written down. Shipped on the wire for a long time
     * with nothing here reading it, which meant the app could not show them at all.
     */
    val swaps: Map<String, List<String>> = emptyMap(),
)

@Serializable
data class NutritionTargets(
    val kcal: Int = 0,
    val proteinG: Int = 0,
    val carbsG: Int = 0,
    val fatG: Int = 0,
    val notes: String = "",
)

@Serializable
data class Micronutrient(
    val id: String = "",
    val label: String = "",
    val unit: String = "",
    val target: Double? = null,
    val ceiling: Double? = null,
    val note: String = "",
)

@Serializable
data class Meal(
    val slot: String = "",
    val name: String = "",
    val items: List<String> = emptyList(),
    val proteinG: Int = 0,
    val kcal: Int = 0,
    /**
     * All five numbers, which is what makes a ticked meal a complete contribution.
     *
     * [proteinG] and [kcal] are the same figures flattened, kept because the timeline's one-line
     * detail reads them and a nested lookup there buys nothing. This is the one the arithmetic
     * uses.
     */
    val nutrients: Nutrients = Nutrients(),
    /**
     * Alternates only: how to pick one when the planned meal doesn't appeal — quick, no-cook,
     * high-protein, vegetarian, dairy-free. Free-form on purpose; this is a filter for someone
     * deciding what to eat, not a taxonomy anything computes against.
     */
    val tags: List<String> = emptyList(),
    /** Alternates only, and often empty: half of them are assembly rather than cooking. */
    val method: String = "",
)

/**
 * The day's shape as offsets from the wake stamp. Nothing movable carries a clock time —
 * meals, supplements and floating sessions are placed from the logged wake time, falling
 * back to [wakeDefault].
 */
@Serializable
data class DayShape(
    val wakeDefault: String = "07:00",
    val bedTarget: String = "23:00",
    val events: List<DayEvent> = emptyList(),
    val work: Work = Work(),
)

/**
 * The working week, and how long it takes to get there.
 *
 * Modelled rather than left in a comment because the planner has to know when the user leaves: on a
 * late wake, the difference between "breakfast is at 09:20" and "breakfast is at 09:20 and you
 * left the house at 07:30" is the difference between a plan and a lie.
 */
@Serializable
data class Work(
    /** Minutes before [WorkShift.start] the user has to leave by. */
    val commuteMinutes: Int = 0,
    val shifts: List<WorkShift> = emptyList(),
) {
    /** The shift on a weekday, or null when that day is off. */
    fun shift(dayKey: String): WorkShift? = shifts.firstOrNull { it.day.equals(dayKey, true) }
}

@Serializable
data class WorkShift(
    val day: String = "",
    val start: String = "",
    val end: String = "",
)

@Serializable
data class DayEvent(
    val id: String = "",
    val kind: String = "",
    val anchor: String = "wake",
    val offset: Int = 0,
    val ref: String? = null,
    val slot: String? = null,
    val title: String? = null,
    val exercises: List<String> = emptyList(),
    /**
     * `kind: routine` only. What ticking this block warms, for the body map alone.
     *
     * Declared on the event rather than on its drills, and that placement is the point: a
     * warm-up drill carries no `muscles:` because the weekly deficit reads those, but the
     * block still genuinely warms tissue. `muscleTargets` comes from a phase's slots and
     * never from the day shape, so nothing here can reach the deficit. The heat is scaled by
     * `TrainingRecord.intensity`, which is 0.35 for mobility — warm, not trained.
     */
    val muscles: List<String> = emptyList(),
    val days: List<String> = emptyList(),
    val optional: Boolean = false,
    val earliest: String? = null,
    val latest: String? = null,
    val gap: Int? = null,
    /**
     * Minutes of clear air this meal wants before a booked class.
     *
     * Eating ten minutes before a weighted circuit is worse than eating an hour before it, so a
     * meal that lands too close to one moves earlier rather than later — the class cannot move.
     */
    val avoidClass: Int = 0,
    val note: String? = null,
)

@Serializable
data class Body(
    val ignore: List<String> = emptyList(),
    val groups: List<MuscleGroup> = emptyList(),
) {
    /** muscle name -> the group it belongs to. A muscle in no group heats nothing. */
    val groupForMuscle: Map<String, String>
        get() = groups.flatMap { group -> group.members.map { it to group.id } }.toMap()

    val recoveryHoursByGroup: Map<String, Int>
        get() = groups.associate { it.id to it.recoveryHours }
}

@Serializable
data class MuscleGroup(
    val id: String = "",
    val name: String = "",
    val side: String? = null,
    val members: List<String> = emptyList(),
    @SerialName("recoveryHours") val recoveryHours: Int = 48,
    /**
     * The coarser group this rolls up into for the readiness list, or empty when this group is
     * its own top level.
     *
     * The plate and the list want different granularities. Drawing the four cuff muscles
     * separately is the point of splitting them — they are trained and missed separately — but
     * four cuff rows in a five-row list say nearly the same thing and crowd out every other
     * region. So the plate draws every structure and the list rolls up.
     */
    val parent: String = "",
)

/**
 * A recovery modality — sleep, sauna, physio, the cycle log.
 *
 * These are real commitments that carry no date, which is why they can't live on the
 * timeline the way a meal or a session does. [caution] is the only place a contraindication
 * is written down, so a screen showing a modality without it is showing half the entry.
 */
@Serializable
data class Modality(
    val id: String = "",
    val name: String = "",
    val frequency: String = "",
    val timingRule: String = "",
    val caution: String = "",
)

/**
 * The periodic layer: what the month asks for, stated per week.
 *
 * An event is a `ref` into [Plan.recovery] rather than a copy of it, so a modality's caution
 * is written once. [MonthEvent.day] is often empty — an unpinned count is a thing to do this
 * month, not on a date, and inventing one would be a lie.
 */
@Serializable
data class Monthly(
    val weeks: List<MonthWeek> = emptyList(),
    val checklist: List<String> = emptyList(),
) {
    /**
     * One total per modality across the whole month, in first-seen order.
     *
     * The month is the unit the plan states these in, so a per-week breakdown would claim
     * more precision than the data has.
     */
    fun totals(): Map<String, Int> {
        val totals = LinkedHashMap<String, Int>()
        for (week in weeks) {
            for (event in week.events) {
                totals[event.ref] = (totals[event.ref] ?: 0) + event.count
            }
        }
        return totals
    }
}

@Serializable
data class MonthWeek(
    val week: Int = 0,
    val focus: String = "",
    val events: List<MonthEvent> = emptyList(),
)

@Serializable
data class MonthEvent(
    val ref: String = "",
    /** Empty when the event is a count for the month rather than a date. */
    val day: String = "",
    val count: Int = 1,
    val note: String = "",
)
