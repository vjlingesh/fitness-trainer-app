package com.fitnesstrainer.droid.data

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

/**
 * The logs are the only copy — no destructive migration, ever. A schema change means a new
 * version plus a real [androidx.room.migration.Migration].
 */
@Database(
    entities = [
        SessionLog::class,
        SetLog::class,
        SleepLog::class,
        MealTick::class,
        SupplementTick::class,
        ExerciseNote::class,
        CustomExercise::class,
        PinnedExercise::class,
        DayShapeOverride::class,
        MealLog::class,
        CycleLog::class,
        ExerciseProgressState::class,
        PainLog::class,
        ScaleLog::class,
    ],
    version = 9,
    exportSchema = true,
)
abstract class AppDatabase : RoomDatabase() {
    abstract fun logs(): LogDao

    companion object {
        @Volatile
        private var instance: AppDatabase? = null

        /**
         * v1 -> v2: the three tables the Workout screen needs.
         *
         * Creates and touches nothing that already exists, which is the only kind of migration
         * this database is allowed — the logs are the only copy. Written out by hand rather than
         * generated so the statements are reviewable; they must match what Room derives from the
         * entities exactly, and `exportSchema` keeps the JSON that proves it.
         */
        val MIGRATION_1_2_STATEMENTS = listOf(
            "CREATE TABLE IF NOT EXISTS `exercise_note` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`sessionId` INTEGER NOT NULL, `exerciseId` TEXT NOT NULL, `text` TEXT NOT NULL, " +
                "`stampedAt` INTEGER NOT NULL)",
            "CREATE INDEX IF NOT EXISTS `index_exercise_note_sessionId_exerciseId` " +
                "ON `exercise_note` (`sessionId`, `exerciseId`)",
            "CREATE TABLE IF NOT EXISTS `custom_exercise` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`exerciseId` TEXT NOT NULL, `name` TEXT NOT NULL, `muscles` TEXT NOT NULL, " +
                "`pattern` TEXT, `createdAt` INTEGER NOT NULL)",
            "CREATE UNIQUE INDEX IF NOT EXISTS `index_custom_exercise_exerciseId` " +
                "ON `custom_exercise` (`exerciseId`)",
            "CREATE TABLE IF NOT EXISTS `pinned_exercise` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`slotTitle` TEXT NOT NULL, `exerciseId` TEXT NOT NULL, `pinnedAt` INTEGER NOT NULL)",
            "CREATE UNIQUE INDEX IF NOT EXISTS `index_pinned_exercise_slotTitle_exerciseId` " +
                "ON `pinned_exercise` (`slotTitle`, `exerciseId`)",
        )

        val MIGRATION_1_2 = object : Migration(1, 2) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_1_2_STATEMENTS.forEach(db::execSQL)
            }
        }

        /** v2 -> v3: one-day retiming overrides for the Today timeline. */
        val MIGRATION_2_3_STATEMENTS = listOf(
            "CREATE TABLE IF NOT EXISTS `day_shape_override` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`dayKey` TEXT NOT NULL, `eventId` TEXT NOT NULL, `at` INTEGER NOT NULL)",
            "CREATE UNIQUE INDEX IF NOT EXISTS `index_day_shape_override_dayKey_eventId` " +
                "ON `day_shape_override` (`dayKey`, `eventId`)",
        )

        val MIGRATION_2_3 = object : Migration(2, 3) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_2_3_STATEMENTS.forEach(db::execSQL)
            }
        }

        /**
         * v3 -> v4: `session_log.wasSwapped`, so the Week grid can tell a slot that was
         * deliberately replaced from one that was simply missed.
         *
         * The first schema change that touches an existing table. `ADD COLUMN` is the one
         * non-destructive `ALTER` SQLite has: it rewrites no row and cannot fail partway. A
         * `NOT NULL` column needs a default, and false is right — every row written before this
         * existed was written by a code path that had no notion of swapping.
         */
        val MIGRATION_3_4_STATEMENTS = listOf(
            "ALTER TABLE `session_log` ADD COLUMN `wasSwapped` INTEGER NOT NULL DEFAULT 0",
        )

        val MIGRATION_3_4 = object : Migration(3, 4) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_3_4_STATEMENTS.forEach(db::execSQL)
            }
        }

        /** v4 -> v5: what was actually eaten, as opposed to what was planned and ticked. */
        val MIGRATION_4_5_STATEMENTS = listOf(
            "CREATE TABLE IF NOT EXISTS `meal_log` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`dayKey` TEXT NOT NULL, `slot` TEXT NOT NULL, `name` TEXT NOT NULL, " +
                "`kcal` INTEGER NOT NULL, `proteinG` INTEGER NOT NULL, `carbsG` INTEGER NOT NULL, " +
                "`fatG` INTEGER NOT NULL, `calciumMg` INTEGER NOT NULL, `described` TEXT, " +
                "`estimateJson` TEXT, `stampedAt` INTEGER NOT NULL)",
            "CREATE INDEX IF NOT EXISTS `index_meal_log_dayKey_slot` ON `meal_log` (`dayKey`, `slot`)",
        )

        val MIGRATION_4_5 = object : Migration(4, 5) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_4_5_STATEMENTS.forEach(db::execSQL)
            }
        }

        /**
         * v5 -> v6: a set can be a band rather than a weight.
         *
         * Two `ADD COLUMN`s, which is the non-destructive kind. Every existing row was a
         * weight — that was the only thing the logger could record — so the default is exactly
         * right for the history already stored, and no row needs rewriting.
         */
        val MIGRATION_5_6_STATEMENTS = listOf(
            "ALTER TABLE `set_log` ADD COLUMN `loadType` TEXT NOT NULL DEFAULT 'weight'",
            "ALTER TABLE `set_log` ADD COLUMN `bandTension` TEXT",
        )

        val MIGRATION_5_6 = object : Migration(5, 6) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_5_6_STATEMENTS.forEach(db::execSQL)
            }
        }

        /** v6 -> v7: the cycle record. A new table, so nothing existing is touched. */
        val MIGRATION_6_7_STATEMENTS = listOf(
            "CREATE TABLE IF NOT EXISTS `cycle_log` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`dayKey` TEXT NOT NULL, `isPeriodStart` INTEGER NOT NULL, `symptoms` TEXT NOT NULL, " +
                "`note` TEXT, `stampedAt` INTEGER NOT NULL)",
            "CREATE UNIQUE INDEX IF NOT EXISTS `index_cycle_log_dayKey` ON `cycle_log` (`dayKey`)",
        )

        val MIGRATION_6_7 = object : Migration(6, 7) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_6_7_STATEMENTS.forEach(db::execSQL)
            }
        }

        /**
         * v7 -> v8: per-exercise ladder progression.
         *
         * Two new tables, so nothing existing is touched. `exercise_progress_state` is keyed
         * by the exercise id rather than an autoincrement, which is why its PRIMARY KEY is
         * declared in the table constraint rather than on the column — that is what Room
         * derives from a String `@PrimaryKey`, and `MigrationTest` compares the two.
         */
        val MIGRATION_7_8_STATEMENTS = listOf(
            "CREATE TABLE IF NOT EXISTS `exercise_progress_state` (`exerciseId` TEXT NOT NULL, " +
                "`rung` INTEGER NOT NULL, `status` TEXT NOT NULL, `heldReason` TEXT, " +
                "`since` INTEGER NOT NULL, PRIMARY KEY(`exerciseId`))",
            "CREATE TABLE IF NOT EXISTS `pain_log` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`exerciseId` TEXT NOT NULL, `at` INTEGER NOT NULL, `severity` TEXT NOT NULL)",
            "CREATE INDEX IF NOT EXISTS `index_pain_log_exerciseId_at` " +
                "ON `pain_log` (`exerciseId`, `at`)",
        )

        val MIGRATION_7_8 = object : Migration(7, 8) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_7_8_STATEMENTS.forEach(db::execSQL)
            }
        }

        /**
         * v8 -> v9: scale_log, the FT-009 body-comp readings table.
         */
        val MIGRATION_8_9_STATEMENTS = listOf(
            "CREATE TABLE IF NOT EXISTS `scale_log` (`id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "`dayKey` TEXT NOT NULL, `stampedAt` INTEGER NOT NULL, `weightLb` REAL NOT NULL, " +
                "`bodyFatPct` REAL NOT NULL, `bmiPct` REAL, `fatFreeWeightLb` REAL, " +
                "`subcutaneousFatPct` REAL, `visceralFat` INTEGER, `bodyWaterPct` REAL, " +
                "`skeletalMusclePct` REAL, `boneMassLb` REAL, `bmrKcal` INTEGER, " +
                "`muscleMassLb` REAL, `proteinPct` REAL, `metabolicAge` INTEGER, `source` TEXT NOT NULL)",
            "CREATE INDEX IF NOT EXISTS `index_scale_log_dayKey` ON `scale_log` (`dayKey`)",
        )

        val MIGRATION_8_9 = object : Migration(8, 9) {
            override fun migrate(db: SupportSQLiteDatabase) {
                MIGRATION_8_9_STATEMENTS.forEach(db::execSQL)
            }
        }

        fun get(context: Context): AppDatabase =
            instance ?: synchronized(this) {
                instance ?: Room.databaseBuilder(
                    context.applicationContext,
                    AppDatabase::class.java,
                    "trainer-logs.db",
                )
                    .addMigrations(
                        MIGRATION_1_2,
                        MIGRATION_2_3,
                        MIGRATION_3_4,
                        MIGRATION_4_5,
                        MIGRATION_5_6,
                        MIGRATION_6_7,
                        MIGRATION_7_8,
                        MIGRATION_8_9,
                    )
                    .build()
                    .also { instance = it }
            }
    }
}
