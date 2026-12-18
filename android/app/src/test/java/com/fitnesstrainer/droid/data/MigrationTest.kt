package com.fitnesstrainer.droid.data

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The hand-written migration has to say exactly what Room derives from the entities.
 *
 * This is the classic Room bug and it is silent until a real device with real data opens the
 * database: add a column to an entity, forget the migration, and the app crashes on launch for
 * everyone who already had the old schema — while every test on a fresh database passes, because
 * a fresh database is created from the entities and never migrated at all.
 *
 * `exportSchema = true` writes what Room expects to `app/schemas/`. Comparing the migration's
 * statements against that catches the drift on the machine that introduced it. It is not a
 * substitute for running the migration (that needs an instrumented test and a device), but it
 * is the half that catches the mistake people actually make.
 */
class MigrationTest {
    private val schemaDir = File("schemas/com.fitnesstrainer.droid.data.AppDatabase")

    private fun statementsFor(version: Int, tables: Set<String>): List<String> {
        val file = File(schemaDir, "$version.json")
        assertTrue(
            "no exported schema at ${file.path}; exportSchema must stay on and the build must " +
                "have run at least once",
            file.exists(),
        )
        val database = Json.parseToJsonElement(file.readText()).jsonObject.getValue("database").jsonObject
        assertEquals(version, database.getValue("version").jsonPrimitive.content.toInt())

        return buildList {
            for (entity in database.getValue("entities").jsonArray) {
                val table = entity.jsonObject.getValue("tableName").jsonPrimitive.content
                if (table !in tables) continue

                fun expand(sql: String) = sql.replace("\${TABLE_NAME}", table)
                add(expand(entity.jsonObject.getValue("createSql").jsonPrimitive.content))
                entity.jsonObject["indices"]?.jsonArray?.forEach { index ->
                    add(expand(index.jsonObject.getValue("createSql").jsonPrimitive.content))
                }
            }
        }
    }

    /** Every migration this database ships, and the tables each one is allowed to create. */
    private val migrations = listOf(
        Triple(
            2,
            setOf("exercise_note", "custom_exercise", "pinned_exercise"),
            AppDatabase.MIGRATION_1_2_STATEMENTS,
        ),
        Triple(
            3,
            setOf("day_shape_override"),
            AppDatabase.MIGRATION_2_3_STATEMENTS,
        ),
        Triple(
            4,
            emptySet(),
            AppDatabase.MIGRATION_3_4_STATEMENTS,
        ),
        Triple(
            5,
            setOf("meal_log"),
            AppDatabase.MIGRATION_4_5_STATEMENTS,
        ),
        Triple(
            6,
            emptySet(),
            AppDatabase.MIGRATION_5_6_STATEMENTS,
        ),
        Triple(
            7,
            setOf("cycle_log"),
            AppDatabase.MIGRATION_6_7_STATEMENTS,
        ),
        Triple(
            8,
            setOf("exercise_progress_state", "pain_log"),
            AppDatabase.MIGRATION_7_8_STATEMENTS,
        ),
        Triple(
            9,
            setOf("scale_log"),
            AppDatabase.MIGRATION_8_9_STATEMENTS,
        ),
    )

    /** Tables that existed before any of the migrations above and must never be touched again. */
    private val preExisting = listOf(
        "session_log",
        "set_log",
        "sleep_log",
        "meal_tick",
        "supplement_tick",
    )

    @Test
    fun `each table-creating migration matches the exported schema exactly`() {
        for ((version, tables, statements) in migrations) {
            if (tables.isEmpty()) continue // a column-only migration creates nothing
            val expected = statementsFor(version, tables)
            assertTrue("v$version should create something", expected.isNotEmpty())
            assertEquals(
                "the v${version - 1}->v$version migration must match the exported schema " +
                    "statement for statement",
                expected.sorted(),
                statements.filter { it.uppercase().startsWith("CREATE ") }.sorted(),
            )
        }
    }

    @Test
    fun `an existing table is only ever added to, never recreated`() {
        // The logs are the only copy. An earlier table appearing in a later migration is fine
        // only when the statement adds a column to it; anything else is rewriting data.
        assertTrue(statementsFor(1, emptySet()).isEmpty()) // forces the v1 schema to exist

        for ((version, _, statements) in migrations) {
            val earlier = preExisting + migrations.filter { it.first < version }.flatMap { it.second }
            for (statement in statements) {
                for (table in earlier) {
                    if ("`$table`" !in statement) continue
                    assertTrue(
                        "the v${version - 1}->v$version migration mentions the existing " +
                            "`$table` without adding a column: $statement",
                        " ADD COLUMN " in statement.uppercase(),
                    )
                }
            }
        }
    }

    @Test
    fun `a column added by a migration exists in the exported schema`() {
        // The mirror of the create check: if the entity and the migration disagree about a
        // column, the app crashes on a database that already has rows and on no other.
        val columnPattern = Regex("ALTER TABLE `(\\w+)` ADD COLUMN `(\\w+)`", RegexOption.IGNORE_CASE)
        for ((version, _, statements) in migrations) {
            for (statement in statements) {
                val match = columnPattern.find(statement) ?: continue
                val (table, column) = match.destructured
                val file = File(schemaDir, "$version.json")
                val database = Json.parseToJsonElement(file.readText())
                    .jsonObject.getValue("database").jsonObject
                val entity = database.getValue("entities").jsonArray.first {
                    it.jsonObject.getValue("tableName").jsonPrimitive.content == table
                }
                val columns = entity.jsonObject.getValue("fields").jsonArray.map {
                    it.jsonObject.getValue("columnName").jsonPrimitive.content
                }
                assertTrue(
                    "v$version adds `$column` to `$table`, which the exported schema does not have",
                    column in columns,
                )
            }
        }
    }

    /**
     * Nothing may destroy data.
     *
     * This started as "only CREATE", which was too strict and had to be relaxed the first time a
     * column was added: `ALTER TABLE … ADD COLUMN` is the one non-destructive `ALTER` SQLite
     * has — it rewrites no row and cannot fail partway. Every *other* `ALTER`, and any `DROP` or
     * `DELETE`, still means data is being rewritten, which this database is never allowed to do
     * because the logs are the only copy.
     */
    @Test
    fun `nothing in any migration destroys data`() {
        for ((_, _, statements) in migrations) {
            for (statement in statements) {
                val upper = statement.uppercase()
                assertTrue("no DROP: $statement", "DROP " !in upper)
                assertTrue("no DELETE: $statement", "DELETE " !in upper)
                assertTrue("no UPDATE: $statement", "UPDATE " !in upper)
                val allowed = upper.startsWith("CREATE ") ||
                    (upper.startsWith("ALTER TABLE ") && " ADD COLUMN " in upper)
                assertTrue("only CREATE or ALTER…ADD COLUMN: $statement", allowed)
            }
        }
    }

    @Test
    fun `an added column carries a default, so existing rows stay readable`() {
        // A NOT NULL column added without one fails on any database that already has rows.
        for ((_, _, statements) in migrations) {
            for (statement in statements.filter { " ADD COLUMN " in it.uppercase() }) {
                if ("NOT NULL" in statement.uppercase()) {
                    assertTrue(
                        "a NOT NULL column needs a DEFAULT: $statement",
                        "DEFAULT" in statement.uppercase(),
                    )
                }
            }
        }
    }

    @Test
    fun `every schema version between one and the current has a migration`() {
        // A gap here is the bug that only shows up on a device that skipped a release.
        val covered = migrations.map { it.first }.toSet()
        val current = migrations.maxOf { it.first }
        assertEquals(
            "versions 2..$current must each have a migration",
            (2..current).toSet(),
            covered,
        )
    }
}
