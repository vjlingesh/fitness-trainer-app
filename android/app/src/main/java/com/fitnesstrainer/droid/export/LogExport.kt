package com.fitnesstrainer.droid.export

import com.fitnesstrainer.droid.data.CustomExercise
import com.fitnesstrainer.droid.data.DayShapeOverride
import com.fitnesstrainer.droid.data.ExerciseNote
import com.fitnesstrainer.droid.data.LogDao
import com.fitnesstrainer.droid.data.MealLog
import com.fitnesstrainer.droid.data.MealTick
import com.fitnesstrainer.droid.data.PinnedExercise
import com.fitnesstrainer.droid.data.SessionLog
import com.fitnesstrainer.droid.data.SetLog
import com.fitnesstrainer.droid.data.SleepLog
import com.fitnesstrainer.droid.data.SupplementTick
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * Everything the phone has recorded, as one JSON file.
 *
 * This is the hand-off back to the repo: share the file, drop it in `logs/`, and the plan can
 * be revised from what actually happened rather than from what was planned.
 *
 * **Nothing here can reach the OpenRouter key.** It lives in its own SharedPreferences file
 * and never in Room, precisely so that this encoder — which walks the whole database — has
 * nothing to find. That is the property `LogExportTest` pins, and it is the reason the key
 * was never allowed into a log row in the first place.
 *
 * The build step is pure: rows in, string out, no `Context` and no clock of its own. That is
 * what makes it testable on the JVM, and [writeFile] is the thin Android-facing wrapper.
 */
object LogExport {
    @Serializable
    data class Payload(
        val exportedAt: String,
        val planGenerated: String,
        val schemaVersion: Int,
        val sessions: List<Session>,
        val sleep: List<Night>,
        val mealTicks: List<Tick>,
        val supplementTicks: List<Tick>,
        val meals: List<Meal>,
        val customExercises: List<Custom>,
        val pinnedExercises: List<Pin>,
        val movedEvents: List<Moved>,
    )

    /**
     * One session with its sets and notes nested underneath it.
     *
     * Nested rather than flat because `sessionId` is an autoincrement local to this phone: it
     * means nothing in the repo, and a flat list keyed by it would force the reader to rebuild
     * a relationship this side already knows.
     */
    @Serializable
    data class Session(
        val day: String,
        val title: String,
        val kind: String,
        val muscles: List<String>,
        val done: Boolean,
        val wasSwapped: Boolean,
        val at: Long,
        val note: String? = null,
        val sets: List<Set> = emptyList(),
        val notes: List<Note> = emptyList(),
    )

    @Serializable
    data class Set(
        val exerciseId: String,
        val setIndex: Int,
        val reps: Int,
        val weightKg: Double? = null,
        val at: Long,
    )

    @Serializable
    data class Note(val exerciseId: String, val text: String, val at: Long)

    /** One night, keyed by the morning it ended on. Half-filled rows are normal. */
    @Serializable
    data class Night(
        val day: String,
        val sleptAt: Long? = null,
        val wakeAt: Long? = null,
        val quality: Int? = null,
    )

    @Serializable
    data class Tick(val day: String, val id: String, val at: Long)

    /**
     * One logged meal.
     *
     * Both numbers travel: [estimate] is the model's untouched answer and the macros beside it
     * are what they were corrected to. The pair is the record — either alone is an
     * unfalsifiable claim. The photo does not travel and never could: it is dropped the moment
     * the estimate comes back, and [described] is all that survives it.
     */
    @Serializable
    data class Meal(
        val day: String,
        val slot: String,
        val name: String,
        val kcal: Int,
        val proteinG: Int,
        val carbsG: Int,
        val fatG: Int,
        val calciumMg: Int,
        val described: String? = null,
        val estimate: String? = null,
        val at: Long,
    )

    @Serializable
    data class Custom(
        val exerciseId: String,
        val name: String,
        val muscles: List<String>,
        val pattern: String? = null,
        val createdAt: Long,
    )

    @Serializable
    data class Pin(val slotTitle: String, val exerciseId: String, val at: Long)

    @Serializable
    data class Moved(val day: String, val eventId: String, val at: Long)

    private val ENCODER = Json {
        prettyPrint = true
        encodeDefaults = true
    }

    /**
     * Assemble the payload. Pure — every row is an argument, including the timestamp.
     *
     * Sets and notes are attached to their session by `sessionId`. A row whose session no
     * longer exists is dropped rather than floated to the top level: it cannot be interpreted
     * without the session that gave it a date and a title, so carrying it would export a
     * number with no way to read it.
     */
    fun build(
        exportedAt: String,
        planGenerated: String,
        schemaVersion: Int,
        sessions: List<SessionLog>,
        sets: List<SetLog>,
        notes: List<ExerciseNote>,
        sleep: List<SleepLog>,
        mealTicks: List<MealTick>,
        supplementTicks: List<SupplementTick>,
        meals: List<MealLog>,
        customExercises: List<CustomExercise>,
        pinnedExercises: List<PinnedExercise>,
        overrides: List<DayShapeOverride>,
    ): Payload {
        val setsBySession = sets.groupBy { it.sessionId }
        val notesBySession = notes.groupBy { it.sessionId }

        return Payload(
            exportedAt = exportedAt,
            planGenerated = planGenerated,
            schemaVersion = schemaVersion,
            sessions = sessions.map { session ->
                Session(
                    day = session.dayKey,
                    title = session.title,
                    kind = session.kind,
                    muscles = session.muscleList,
                    done = session.done,
                    wasSwapped = session.wasSwapped,
                    at = session.stampedAt,
                    note = session.note,
                    sets = setsBySession[session.id].orEmpty().map {
                        Set(it.exerciseId, it.setIndex, it.reps, it.weightKg, it.stampedAt)
                    },
                    notes = notesBySession[session.id].orEmpty().map {
                        Note(it.exerciseId, it.text, it.stampedAt)
                    },
                )
            },
            sleep = sleep.map { Night(it.dayKey, it.sleptAt, it.wakeAt, it.quality) },
            mealTicks = mealTicks.map { Tick(it.dayKey, it.slot, it.stampedAt) },
            supplementTicks = supplementTicks.map { Tick(it.dayKey, it.supplementId, it.takenAt) },
            meals = meals.map {
                Meal(
                    day = it.dayKey,
                    slot = it.slot,
                    name = it.name,
                    kcal = it.kcal,
                    proteinG = it.proteinG,
                    carbsG = it.carbsG,
                    fatG = it.fatG,
                    calciumMg = it.calciumMg,
                    described = it.described,
                    estimate = it.estimateJson,
                    at = it.stampedAt,
                )
            },
            customExercises = customExercises.map {
                Custom(
                    it.exerciseId,
                    it.name,
                    it.muscles.split(",").filter(String::isNotBlank),
                    it.pattern,
                    it.createdAt,
                )
            },
            pinnedExercises = pinnedExercises.map { Pin(it.slotTitle, it.exerciseId, it.pinnedAt) },
            movedEvents = overrides.map { Moved(it.dayKey, it.eventId, it.at) },
        )
    }

    fun encode(payload: Payload): String = ENCODER.encodeToString(Payload.serializer(), payload)

    /** Read every table and encode. One snapshot, taken once. */
    suspend fun collect(
        dao: LogDao,
        exportedAt: String,
        planGenerated: String,
        schemaVersion: Int,
    ): Payload = build(
        exportedAt = exportedAt,
        planGenerated = planGenerated,
        schemaVersion = schemaVersion,
        sessions = dao.allSessions(),
        sets = dao.allSets(),
        notes = dao.allNotes(),
        sleep = dao.allSleep(),
        mealTicks = dao.allMealTicks(),
        supplementTicks = dao.allSupplementTicks(),
        meals = dao.allMealLogs(),
        customExercises = dao.allCustomExercises(),
        pinnedExercises = dao.allPinnedExercises(),
        overrides = dao.allOverrides(),
    )
}
