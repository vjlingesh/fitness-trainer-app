package com.fitnesstrainer.droid.ui.screens

import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.engine.MuscleHeat
import com.fitnesstrainer.droid.engine.SessionResolver
import com.fitnesstrainer.droid.ui.body.BodyLayout
import com.fitnesstrainer.droid.ui.body.BodyMeshPayload
import com.fitnesstrainer.droid.ui.body.BodyMeshView
import com.fitnesstrainer.droid.ui.body.GroupDetailSheet
import com.fitnesstrainer.droid.ui.body.LayerSwitch
import com.fitnesstrainer.droid.ui.body.MESH_DARK
import com.fitnesstrainer.droid.ui.body.Readiness
import com.fitnesstrainer.droid.ui.body.readiness
import com.fitnesstrainer.droid.ui.components.PlanError
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Screen
import com.fitnesstrainer.droid.ui.rememberLogs
import com.fitnesstrainer.droid.ui.rememberPlan
import com.fitnesstrainer.droid.ui.rememberResolvedCatalog
import com.fitnesstrainer.droid.ui.rememberToday
import com.fitnesstrainer.droid.ui.theme.LocalIsDark
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.heat
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import java.time.LocalDateTime
import kotlin.math.roundToInt

/**
 * Front and back anatomy plates, filled along the heat ramp.
 *
 * Fill is outstanding recovery, so a hot group is one to leave alone and a cold one is ready —
 * the screen exists to make that obvious without reading anything.
 *
 * Cold is still the answer to "what do I train", as it was when fill meant exposure: then
 * because the group was neglected, now because it has recovered. What cold no longer tells you
 * on its own is which of those two it is, so the list beside the plates carries days since.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BodyScreen() {
    val today = rememberToday()
    val result = rememberPlan()
    val plan = result.getOrNull()
    if (plan == null) {
        PlanError(result.exceptionOrNull() ?: IllegalStateException("plan.json missing"))
        return
    }

    val windowStart = today.minusDays(MuscleHeat.lookbackHours(plan.body) / 24 + 1)
    val logs = rememberLogs(windowStart, today)
    // Fresh rather than cached: a cached "now" freezes the decay, and a session logged after
    // the cache reads as a future stamp that MuscleHeat drops outright.
    val now = remember(today, logs) { LocalDateTime.now() }

    // The hand-typed movements go in too: a session made entirely of them otherwise heats
    // whatever the slot declared, or nothing at all.
    // The resolved catalog, not `plan.exercisesById`: a screen reading the raw one shows the
    // anchor's default rung while the rest of the app shows the rung the user is actually on.
    val byId = rememberResolvedCatalog(plan)
    val heatByGroup =
        SessionResolver.heat(today, now, plan, logs.sessions, logs.sets, byId, logs.customExercises)
    val lastTrained =
        SessionResolver.lastTrained(today, plan, logs.sessions, logs.sets, byId, logs.customExercises)
    val readiest = readiness(plan.body.groups, heatByGroup, lastTrained)

    // Only draw what this catalog actually declares. BodyLayout is the superset of what either
    // app needs, and a drawn region with no group behind it can never fill — it would sit
    // inert forever and read as a fully recovered muscle.
    val groupIds = remember(plan) { plan.body.groups.map { it.id }.toSet() }
    val front = remember(groupIds) { BodyLayout.front.filter { it.id in groupIds } }
    val back = remember(groupIds) { BodyLayout.back.filter { it.id in groupIds } }

    // Android's reduce-motion is the platform's own animator scale, not a preference of ours.
    val context = LocalContext.current
    val reduceMotion = remember(context) {
        Settings.Global.getFloat(
            context.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            1f,
        ) == 0f
    }

    // The screen is a reading being taken, not a static plate, so the sweep plays on entry.
    var revealed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { revealed = true }

    var selectedId by remember { mutableStateOf<String?>(null) }
    var deepShown by remember { mutableStateOf(false) }
    val dark = LocalIsDark.current

    // The map is a WebView, so it announces nothing of its own — the 2D plate this replaced
    // built the reading and it was dropped in the port. Every group, not the five the list
    // below shows: the other twenty-seven exist only inside the mesh, and tapping it is the
    // only route to their detail sheet.
    val reading = remember(heatByGroup, plan.body.groups) {
        plan.body.groups.joinToString(". ") { group ->
            val percent = ((1.0 - (heatByGroup[group.id] ?: 0.0)) * 100).roundToInt()
            "${group.name}, $percent per cent recovered"
        }
    }

    Screen(title = "Body", subtitle = "Recovery, not exposure") {
        item {
            BodyMeshView(
                // MESH_DARK for the ramp, `dark` for the render two lines below, and they are
                // different questions. The ramp's cold end is what an untrained group is
                // painted, and the light ramp's cold end is nearly the paper — pointing it at
                // this figure erases every muscle the user has not trained this week. On paper the
                // dark ramp is lifted a third of the way to the page instead, which keeps the
                // one ramp and stops a recovered body reading as a silhouette.
                colours = BodyMeshPayload.colours(
                    heatByGroup = heatByGroup,
                    groups = plan.body.groups,
                    dark = MESH_DARK,
                    lift = if (dark) 0f else BodyMeshPayload.PAPER_LIFT,
                    page = MaterialTheme.colorScheme.background,
                ),
                deepGroupIds = BodyMeshPayload.deepGroupIds(plan.body.groups),
                deepShown = deepShown,
                selectedId = selectedId,
                dark = dark,
                onTap = { selectedId = it },
                modifier = Modifier
                    .fillMaxWidth()
                    // 380 of render plus the air the stage's fade lives in — the view pads the
                    // WebView by that much, so the figure is the size it always was.
                    .height(380.dp + Space.xxl * 2)
                    .semantics { contentDescription = "Body map. $reading" },
            )
        }

        item { LayerSwitch(deepShown = deepShown, onChange = { deepShown = it }) }

        // The legend is the map's key, so it takes the map's ramp — MESH_DARK, not the app's.
        // The readiness dots below it keep the app's: they sit in a text row, where the dark
        // ramp's cold end is a near-black dot on a pale line and "recovered" stops reading as
        // quiet.
        item { HeatLegend(MESH_DARK) }

        item { RuledHeader(title = "Ready to train", trailing = "DAYS SINCE") }

        readiest.take(5).forEachIndexed { index, entry ->
            item {
                Column {
                    if (index > 0) RowRule(inset = 0.dp)
                    ReadinessRow(entry, dark) { selectedId = entry.group.id }
                }
            }
        }
    }

    val selected = selectedId?.let { id -> plan.body.groups.firstOrNull { it.id == id } }
    if (selected != null) {
        val sheetState = rememberModalBottomSheetState()
        ModalBottomSheet(
            onDismissRequest = { selectedId = null },
            sheetState = sheetState,
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            GroupDetailSheet(
                group = selected,
                days = lastTrained[selected.id],
                exercises = remember(selected) {
                    val members = selected.members.toSet()
                    plan.exercises.filter { it.muscles.any(members::contains) }
                },
            )
        }
    }
}

/** The legend is the ramp itself — one hue, cold to hot, so it reads as one quantity. */
@Composable
private fun HeatLegend(dark: Boolean) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(Space.sm),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("recovered", style = text(TextRole.Micro), color = MaterialTheme.inkFaint)
        Row(
            Modifier
                .weight(1f)
                .height(8.dp)
                .clip(CircleShape),
        ) {
            repeat(12) { step ->
                Box(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .background(heat(step / 11f, dark)),
                )
            }
        }
        Text("recovering", style = text(TextRole.Micro), color = MaterialTheme.inkFaint)
    }
}

@Composable
private fun ReadinessRow(entry: Readiness, dark: Boolean, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(vertical = Space.md),
        horizontalArrangement = Arrangement.spacedBy(Space.md),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(9.dp)
                .clip(CircleShape)
                .background(heat(entry.heat.toFloat(), dark)),
        )
        Text(
            entry.group.name,
            style = text(TextRole.Body),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f),
        )
        Text(
            entry.days?.toString() ?: "never",
            style = figure(TextRole.Body, FontWeight.SemiBold),
            color = MaterialTheme.inkFaint,
        )
    }
}
