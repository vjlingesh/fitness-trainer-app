package com.fitnesstrainer.droid.ui.theme

import com.fitnesstrainer.droid.ui.body.MESH_DARK
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * That the stored override actually reaches [LocalIsDark], which is the failure this feature is
 * one careless edit away from.
 *
 * `LocalIsDark` is provided in exactly one place, from `TrainerTheme`'s own `darkTheme`
 * parameter, and every dark-flag consumer in the app — the body plate, the readiness dots,
 * `inkFaint` — reads it from there. So an override threaded into anything *other* than that
 * parameter (a boolean only the picker itself displays, say) leaves the body map painting
 * `isSystemInDarkTheme()`'s ramp while the rest of the app switches. The symptom is visual, on a
 * device, on one screen; the cause is one argument.
 *
 * **The 3D mesh payload and the heat legend are the documented exception and are pinned to
 * `MESH_DARK` instead** — they render on the map's own dark stage in both app themes, so
 * following `LocalIsDark` there is what paints the wrong ramp rather than what prevents it. See
 * `the map's ramp is pinned to its stage, not to the app theme`.
 *
 * Asserted against the source text because the mechanism is composition wiring and this module
 * has no instrumented suite — `BodyMeshContractTest` reads `src/main` off disk for the same
 * reason. A source assertion cannot prove the composition recomposes; it can prove the one
 * argument that carries the override is still being passed, which is the mistake that is
 * actually available to make. What a source check cannot see is listed in this repo's CLAUDE.md
 * under the device-only verification for FT-017.
 */
class ThemeWiringTest {
    private val main = File("src/main/java/com/fitnesstrainer/droid")

    private fun sources(): List<File> = main.walkTopDown().filter { it.extension == "kt" }.toList()

    /**
     * Source with its comments removed.
     *
     * Every symbol these assertions look for is also named in prose right beside the code that
     * uses it — the KDoc on `ThemeMode` and the note on `ThemeSwitch` both spell out
     * `isSystemInDarkTheme()` in order to say not to call it. Matching raw text would count
     * those as calls, which is the opposite of what they say.
     */
    private fun code(file: File): String = file.readText()
        .replace(Regex("""/\*.*?\*/""", RegexOption.DOT_MATCHES_ALL), "")
        .replace(Regex("""(?<!:)//.*"""), "")

    @Test
    fun `every TrainerTheme call site passes a resolved darkTheme`() {
        val callSites = sources().filter { file ->
            file.name != "Theme.kt" && code(file).contains("TrainerTheme(")
        }
        assertTrue(
            "no TrainerTheme call site passes darkTheme at all — the override reaches nothing",
            callSites.isNotEmpty(),
        )
        callSites.forEach { file ->
            val text = code(file)
            // The argument has to be the resolved one. `TrainerTheme { … }` with no argument
            // takes the default and silently ignores the stored choice.
            assertTrue(
                "${file.name} calls TrainerTheme without darkTheme =",
                text.contains("TrainerTheme(") && text.contains("darkTheme ="),
            )
            assertTrue(
                "${file.name} passes a darkTheme that does not come from ThemeMode.resolveDark",
                text.contains("resolveDark("),
            )
        }
    }

    @Test
    fun `only the theme seam asks the system what the device is set to`() {
        // "Ask the composition whether it is dark, never the system." A second reader of
        // isSystemInDarkTheme() is a second answer, and the override only ever moves one of them.
        val readers = sources()
            .filter { code(it).contains("isSystemInDarkTheme()") }
            .map { it.name }
            .toSortedSet()
        assertEquals(sortedSetOf("MainActivity.kt", "Theme.kt"), readers)
    }

    /**
     * The second token with one documented meaning, held the same way as the first.
     *
     * `chartLuminance`/`chartBloom` are the cool cyan the Body Comp charts glow in, and they
     * mean nothing else anywhere. A prefix match on `chart` catches both — a pair is one meaning
     * rather than two, and a token outside the audit is a hole in the audit.
     *
     * The budget is per *file* rather than per use. The accent's rule (which this repo states in
     * CLAUDE.md as greppable rather than testable) is about how often; this token's whole rule is
     * *where*, and one chart legitimately reaches for it a dozen times to draw one line. Counting
     * those would make every tweak to the glow a test edit while catching nothing the file list
     * does not. Twin of ios's `DesignSystemTests` assertion.
     */
    @Test
    fun `the chart luminance is confined to the body comp charts`() {
        val users = sources()
            .filter { it.name != "Theme.kt" }
            .filter { file ->
                code(file).contains("MaterialTheme.chartLuminance") ||
                    code(file).contains("MaterialTheme.chartBloom")
            }
            .map { it.name }
            .toSortedSet()
        assertEquals(
            "chartLuminance means body-comp chart luminance and lives only on that screen",
            sortedSetOf("BodyCompScreen.kt"),
            users,
        )
    }

    /**
     * The exception to the rule above, held by the same mechanism — and it is half an exception
     * now, which is why it is worth pinning both halves in one place.
     *
     * The map has no stage of its own any more: the figure stands on the page in both themes.
     * body.html has **one palette** — bone is bone on either ground — and the light page is
     * adapted for by lifting the ramp towards it, which raises the muscle and leaves the
     * skeleton alone.
     *
     * The **heat ramp** does not. Its cold end is what an untrained group is painted, and the
     * light ramp's cold end is a hair off the paper — point it at this figure and every muscle
     * the user has not trained this week disappears. That is the mannequin the old dark plate was
     * invented to hide, arriving by a different route. So the payload and the legend keep
     * `MESH_DARK` while the view beside them takes `dark`, and the two are three lines apart,
     * which is exactly how a later edit "tidies" them into agreement and breaks one of them.
     * The symptom either way is a washed-out map; nothing else fails.
     *
     * The **lift** is the third value and the one most likely to be "simplified" away, because
     * it looks like a duplicate of the flag above it. It is not: the ramp is chosen dark and
     * then raised towards the page, which is a statement about the ground rather than about
     * recovery. Dropped, a fully recovered body crushes to a black silhouette on paper; applied
     * in dark mode as well, the ramp washes into the near-black canvas from the other side.
     */
    @Test
    fun `the map's ramp is fixed dark, and its render follows the app`() {
        assertTrue("MESH_DARK is the map's fixed ramp", MESH_DARK)
        val screen = code(File(main, "ui/screens/BodyScreen.kt"))
        assertTrue(
            "the mesh payload must be built with MESH_DARK, never the app's dark flag",
            screen.contains("dark = MESH_DARK,"),
        )
        assertTrue(
            "on paper that ramp is lifted towards the page, and only on paper",
            screen.contains("lift = if (dark) 0f else BodyMeshPayload.PAPER_LIFT,"),
        )
        assertTrue(
            "the heat legend keys the map, so it takes the map's ramp",
            screen.contains("HeatLegend(MESH_DARK)"),
        )
        assertTrue(
            "the render's palette is the app's, so bone is visible on whichever page it stands on",
            screen.contains("dark = dark,"),
        )
        // Bone is bone on both grounds. It was briefly tuned per ground and the skeleton came out
        // the same value as the muscle around it — bone's contrast is against the muscle it sits
        // in, not against the page, and the page is adapted for by the lift above instead.
        val page = File("src/main/assets/bodymesh/body.html").readText()
        val bones = Regex("bone: (0x[0-9a-f]{6})").findAll(page).map { it.groupValues[1] }.toList()
        assertEquals("body.html declares exactly one bone value", 1, bones.size)
    }

    @Test
    fun `LocalIsDark is provided once, and from the darkTheme parameter`() {
        val providers = sources().filter { code(it).contains("LocalIsDark provides") }
        assertEquals(
            "LocalIsDark must be provided in Theme.kt alone",
            listOf("Theme.kt"),
            providers.map { it.name },
        )
        assertTrue(
            "LocalIsDark must be provided the darkTheme parameter, not a fresh system read",
            code(providers.single()).contains("LocalIsDark provides darkTheme"),
        )
    }
}
