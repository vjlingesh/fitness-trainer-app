package com.fitnesstrainer.droid.data

import androidx.room.Dao
import androidx.room.Delete
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow

@Dao
interface LogDao {
    @Query("SELECT * FROM session_log WHERE dayKey = :dayKey")
    fun sessions(dayKey: String): Flow<List<SessionLog>>

    @Query("SELECT * FROM session_log WHERE dayKey BETWEEN :from AND :to")
    fun sessionsBetween(from: String, to: String): Flow<List<SessionLog>>

    @Query("SELECT * FROM session_log WHERE dayKey = :dayKey AND title = :title LIMIT 1")
    suspend fun session(dayKey: String, title: String): SessionLog?

    @Upsert
    suspend fun put(log: SessionLog): Long

    @Delete
    suspend fun delete(log: SessionLog)

    @Query("SELECT * FROM set_log WHERE dayKey BETWEEN :from AND :to")
    fun setsBetween(from: String, to: String): Flow<List<SetLog>>

    @Query("SELECT * FROM set_log WHERE sessionId = :sessionId ORDER BY setIndex")
    fun sets(sessionId: Long): Flow<List<SetLog>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun put(set: SetLog): Long

    @Query("SELECT * FROM sleep_log WHERE dayKey = :dayKey LIMIT 1")
    fun sleep(dayKey: String): Flow<SleepLog?>

    @Upsert
    suspend fun put(log: SleepLog)

    @Query("SELECT * FROM meal_tick WHERE dayKey = :dayKey")
    fun mealTicks(dayKey: String): Flow<List<MealTick>>

    @Upsert
    suspend fun put(tick: MealTick)

    @Query("DELETE FROM meal_tick WHERE dayKey = :dayKey AND slot = :slot")
    suspend fun clearMealTick(dayKey: String, slot: String)

    @Query("SELECT * FROM supplement_tick WHERE dayKey = :dayKey")
    fun supplementTicks(dayKey: String): Flow<List<SupplementTick>>

    /**
     * A week of ticks, which is the window a `per_week` quota is spread and caught up over.
     *
     * Scoped like [sessionsBetween] rather than to one day: the day's own ticks say whether a
     * dose has been taken, and only the week says whether one is owed.
     */
    @Query("SELECT * FROM supplement_tick WHERE dayKey BETWEEN :from AND :to")
    fun supplementTicksBetween(from: String, to: String): Flow<List<SupplementTick>>

    @Upsert
    suspend fun put(tick: SupplementTick)

    @Query("DELETE FROM supplement_tick WHERE dayKey = :dayKey AND supplementId = :id")
    suspend fun clearSupplementTick(dayKey: String, id: String)

    @Query("SELECT * FROM exercise_note WHERE sessionId = :sessionId ORDER BY stampedAt")
    fun notes(sessionId: Long): Flow<List<ExerciseNote>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun put(note: ExerciseNote): Long

    @Query("SELECT * FROM custom_exercise ORDER BY name")
    fun customExercises(): Flow<List<CustomExercise>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun put(exercise: CustomExercise): Long

    @Query("SELECT * FROM pinned_exercise")
    fun pinnedExercises(): Flow<List<PinnedExercise>>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun put(pin: PinnedExercise): Long

    @Query("DELETE FROM pinned_exercise WHERE slotTitle = :slotTitle AND exerciseId = :exerciseId")
    suspend fun unpin(slotTitle: String, exerciseId: String)

    @Query("SELECT * FROM day_shape_override WHERE dayKey = :dayKey")
    fun overrides(dayKey: String): Flow<List<DayShapeOverride>>

    @Upsert
    suspend fun put(override: DayShapeOverride)

    @Query("DELETE FROM day_shape_override WHERE dayKey = :dayKey AND eventId = :eventId")
    suspend fun clearOverride(dayKey: String, eventId: String)

    @Query("SELECT * FROM sleep_log WHERE dayKey = :dayKey LIMIT 1")
    suspend fun sleepRow(dayKey: String): SleepLog?

    @Query("SELECT * FROM meal_log WHERE dayKey = :dayKey ORDER BY stampedAt")
    fun mealLogs(dayKey: String): Flow<List<MealLog>>

    @Upsert
    suspend fun put(log: MealLog)

    @Delete
    suspend fun delete(log: MealLog)

    @Query("SELECT * FROM cycle_log WHERE dayKey = :dayKey LIMIT 1")
    fun cycle(dayKey: String): Flow<CycleLog?>

    @Upsert
    suspend fun put(log: CycleLog)

    @Delete
    suspend fun delete(log: CycleLog)

    @Query("SELECT * FROM cycle_log WHERE dayKey = :dayKey LIMIT 1")
    suspend fun cycleRow(dayKey: String): CycleLog?

    /** Period starts, newest first — what a cycle length is computed from. */
    @Query("SELECT * FROM cycle_log WHERE isPeriodStart = 1 ORDER BY dayKey DESC")
    fun periodStarts(): Flow<List<CycleLog>>

    // MARK: - Export
    //
    // Whole-table reads, used by `LogExport` and nothing else. Every other query on this DAO
    // is scoped to a day because that is what a screen shows; the export is the one caller
    // that wants the lot. They are suspend rather than Flow deliberately — an export is a
    // snapshot taken once, not a subscription.

    @Query("SELECT * FROM session_log ORDER BY dayKey, title")
    suspend fun allSessions(): List<SessionLog>

    @Query("SELECT * FROM set_log ORDER BY dayKey, sessionId, setIndex")
    suspend fun allSets(): List<SetLog>

    @Query("SELECT * FROM sleep_log ORDER BY dayKey")
    suspend fun allSleep(): List<SleepLog>

    @Query("SELECT * FROM meal_tick ORDER BY dayKey, slot")
    suspend fun allMealTicks(): List<MealTick>

    @Query("SELECT * FROM supplement_tick ORDER BY dayKey, supplementId")
    suspend fun allSupplementTicks(): List<SupplementTick>

    @Query("SELECT * FROM meal_log ORDER BY dayKey, stampedAt")
    suspend fun allMealLogs(): List<MealLog>

    @Query("SELECT * FROM exercise_note ORDER BY stampedAt")
    suspend fun allNotes(): List<ExerciseNote>

    @Query("SELECT * FROM custom_exercise ORDER BY name")
    suspend fun allCustomExercises(): List<CustomExercise>

    @Query("SELECT * FROM pinned_exercise")
    suspend fun allPinnedExercises(): List<PinnedExercise>

    @Query("SELECT * FROM day_shape_override ORDER BY dayKey, eventId")
    suspend fun allOverrides(): List<DayShapeOverride>

    @Query("SELECT * FROM cycle_log ORDER BY dayKey")
    suspend fun allCycle(): List<CycleLog>

    // ---- Per-exercise ladder progression ----

    /**
     * Every exercise that has had a ladder decision made about it.
     *
     * Read whole rather than per-exercise: the screens resolve the entire catalog map in one
     * pass, and the table has one row per laddered exercise — tens, not thousands.
     */
    @Query("SELECT * FROM exercise_progress_state")
    fun progressStates(): Flow<List<ExerciseProgressState>>

    @Upsert
    suspend fun put(state: ExerciseProgressState)

    @Query("SELECT * FROM pain_log WHERE at >= :since ORDER BY at")
    fun painSince(since: Long): Flow<List<PainLog>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun put(pain: PainLog): Long

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun put(log: ScaleLog)

    @Query("SELECT * FROM scale_log ORDER BY stampedAt DESC")
    fun scaleReadings(): Flow<List<ScaleLog>>

    @Query("SELECT * FROM scale_log ORDER BY stampedAt DESC LIMIT 1")
    suspend fun latestScaleReading(): ScaleLog?

    @Query("SELECT * FROM scale_log WHERE dayKey = :dayKey LIMIT 1")
    suspend fun scaleReading(dayKey: String): ScaleLog?
}
