package com.fitnesstrainer.droid.ui.screens

import android.provider.Settings
import androidx.compose.animation.core.withInfiniteAnimationFrameMillis
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.toRect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.fitnesstrainer.droid.data.AppDatabase
import com.fitnesstrainer.droid.data.ScaleLog
import com.fitnesstrainer.droid.engine.BodyCalibration
import com.fitnesstrainer.droid.engine.BodyComposition
import com.fitnesstrainer.droid.engine.TrendCorrection
import com.fitnesstrainer.droid.plan.Calibration
import com.fitnesstrainer.droid.plan.PlanDates
import com.fitnesstrainer.droid.plan.Scan
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.Panel
import com.fitnesstrainer.droid.ui.components.PlanError
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.components.Screen
import com.fitnesstrainer.droid.ui.rememberPlan
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.chartBloom
import com.fitnesstrainer.droid.ui.theme.chartLuminance
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sin

/**
 * Body-comp readings, the modelled composition that follows from them, and the trend picture.
 * Reached from More. Compose twin of ios's `BodyCompView.swift` — same visual intent, hand-drawn
 * `Canvas` charts in place of Swift Charts (no charting library in-tree).
 *
 * The headline is [BodyComposition]: a de-biased scale weight against the newest DEXA scan's lean
 * projected forward. The scale's own body-fat reading is shown beside it and stated to be logged
 * only — it does not drive the estimate, for the reasons written out on that engine. A catalog
 * with no scans and no calibration simply shows no headline; that is the supported state, not an empty card full of zeros.
 *
 * `BodyCalibration` stays underneath as a cross-check ("what does the scale's body-fat reading
 * correspond to"), and it keeps its honesty rules: a corrected figure is never shown without the
 * raw reading beside it, and zero anchors reads as explicitly uncalibrated rather than a
 * silently-uncorrected number.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BodyCompScreen() {
    val result = rememberPlan()
    val plan = result.getOrNull()
    if (plan == null) {
        PlanError(result.exceptionOrNull() ?: IllegalStateException("plan.json missing"))
        return
    }

    val context = LocalContext.current
    val dao = remember { AppDatabase.get(context).logs() }
    val scope = rememberCoroutineScope()

    val readings by dao.scaleReadings().collectAsStateWithLifecycle(emptyList())
    var showingEntry by remember { mutableStateOf(false) }

    val derived = remember(readings, plan.metrics) {
        derive(readings, plan.metrics.scans, plan.metrics.calibration)
    }

    // Android's reduce-motion is the platform's own animator scale, not a preference of ours —
    // same read `BodyScreen` makes before it decides whether to sweep the body map.
    val reduceMotion = remember(context) {
        Settings.Global.getFloat(
            context.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            1f,
        ) == 0f
    }
    // One clock for both charts: two would be two frame subscriptions for one screen, and the
    // two panels' sheens would drift out of step within a minute. Null means nothing moves.
    val phase = rememberChartPhase(enabled = readings.isNotEmpty() && !reduceMotion)

    val weightPoints = remember(readings) {
        readings.sortedBy { it.dayKey }.map { TrendPoint(PlanDates.date(it.dayKey), it.weightLb) }
    }
    val fatPoints = remember(derived.corrected) {
        derived.corrected.map { (day, value) -> TrendPoint(day, value) }
    }

    Screen(
        title = "Body Comp",
        subtitle = if (readings.isEmpty()) {
            null
        } else {
            "${readings.size} reading${if (readings.size == 1) "" else "s"} logged"
        },
    ) {
        item { compositionCard(derived) }
        item { calibrationCard(derived.latest) }
        item {
            InstrumentButton(title = "Log Reading", filled = false) { showingEntry = true }
        }
        if (readings.isNotEmpty()) {
            // Two charts, two scales, never one axis — a weight in pounds and a body-fat
            // percentage share nothing but a date range, and one axis would invent a
            // relationship between them. They share the clock and nothing else.
            item { TrendChart(title = "Weight", unit = "lb", points = weightPoints, phase = phase) }
            item {
                TrendChart(
                    title = "Corrected body fat",
                    unit = "%",
                    points = fatPoints,
                    phase = phase,
                )
            }
        }
        derived.trendSuggestion?.let { suggestion -> item { trendCard(suggestion) } }
    }

    if (showingEntry) {
        val sheetState = rememberModalBottomSheetState()
        ModalBottomSheet(
            onDismissRequest = { showingEntry = false },
            sheetState = sheetState,
            containerColor = MaterialTheme.colorScheme.background,
        ) {
            ScaleReadingEntrySheet(
                onSave = { row ->
                    scope.launch { dao.put(row) }
                    showingEntry = false
                },
                onCancel = { showingEntry = false },
            )
        }
    }
}

/**
 * Everything the screen reads from `BodyCalibration`/`TrendCorrection`, computed once per
 * `remember` and shared between the calibration card, both charts and the trend card — `anchors`
 * scans every reading against every scan, so it must not be recomputed per row.
 */
internal data class Derived(
    /**
     * The headline. Null with no calibration, no scan or no reading — "no estimate", which is
     * the permanent state of a catalog with no scans and is not the same thing as zeros.
     */
    val estimate: BodyComposition.Estimate?,
    /**
     * The newest reading exactly as the scale gave it, shown beside the estimate so the screen
     * never presents a modelled number as a measured one.
     */
    val latestReading: ScaleLog?,
    val latest: BodyCalibration.Correction?,
    /** DEXA-corrected fat percentage per reading, oldest first. */
    val corrected: List<Pair<LocalDate, Double>>,
    val trendSuggestion: TrendCorrection.Suggestion?,
)

/**
 * `LocalDate` comes from [ScaleLog.dayKey] — the calendar day the reading was recorded on —
 * never from [ScaleLog.stampedAt] read against the *current* zone. `stampedAt` is a fixed instant;
 * re-deriving "which day" from it at evaluation time means a reading can move days across a
 * timezone change or DST boundary, while `dayKey` is a stable fact set once, at the time of entry.
 */
private fun dexaReading(row: ScaleLog, zone: ZoneId): BodyCalibration.Reading =
    BodyCalibration.Reading(
        date = PlanDates.date(row.dayKey).atStartOfDay(zone).toInstant(),
        bodyFatPct = row.bodyFatPct,
    )

/**
 * The window the trend is stated over. [TrendCorrection] takes the first and last of whatever
 * it is handed, so the window has to be applied here or "21-day trend" means "every reading ever
 * logged" — after a year that compares January's reading to this morning's, and
 * `MINIMUM_READINGS` counts a lifetime rather than a month.
 */
internal const val TREND_WINDOW_DAYS = 21L

/**
 * Internal and value-taking so the window above is testable without a Room `Flow`.
 *
 * [calibration] has no default on purpose: null is a real answer here ("no estimate") and a
 * default is exactly how a caller reaches it without meaning to.
 */
internal fun derive(
    readings: List<ScaleLog>,
    scans: List<Scan>,
    calibration: Calibration?,
    today: LocalDate = LocalDate.now(),
): Derived {
    val zone = ZoneId.systemDefault()
    val sorted = readings.sortedBy { it.dayKey }
    val anchors = BodyCalibration.anchors(scans, sorted.map { dexaReading(it, zone) }, zone)

    fun correctedFatPct(row: ScaleLog): Double =
        when (val c = BodyCalibration.correctedFatPct(dexaReading(row, zone), anchors)) {
            is BodyCalibration.Correction.Uncalibrated -> c.raw
            is BodyCalibration.Correction.Corrected -> c.value
        }

    val corrected = sorted.map { row -> PlanDates.date(row.dayKey) to correctedFatPct(row) }

    val latest = readings.maxByOrNull { it.dayKey }?.let { row ->
        BodyCalibration.correctedFatPct(dexaReading(row, zone), anchors)
    }

    val newest = sorted.lastOrNull()
    val estimate = BodyComposition.estimate(scans, calibration, newest?.weightLb, today)

    val windowStart = today.minusDays(TREND_WINDOW_DAYS)
    // True weight, not corrected fat mass. The fat-mass series this used to build was derived
    // from the scale's body-fat reading, which two paired DEXA/scale mornings showed moves in
    // the wrong direction over a long span — see [TrendCorrection]. A constant bias cancels out
    // of a slope, so a missing calibration costs the trend nothing; it is subtracted anyway so
    // the numbers behind the card are the real ones.
    val bias = calibration?.weightBiasLb ?: 0.0
    val weightByDate = sorted
        .map { PlanDates.date(it.dayKey) to (it.weightLb - bias) }
        .filter { (day, _) -> !day.isBefore(windowStart) }
    // `suggest` enforces the minimum-readings rule itself, now against the window rather than
    // the whole log.
    val trendSuggestion = TrendCorrection.suggest(weightByDate, targetLbPerWeek = -0.5)

    return Derived(estimate, newest, latest, corrected, trendSuggestion)
}

/**
 * The card's lines, built as plain strings before any of them reaches a composable — twin of
 * ios's `BodyCompView.compositionLines`, and assertable without rendering anything.
 */
internal fun compositionLines(derived: Derived): Triple<String, String, List<String>>? {
    val estimate = derived.estimate ?: return null
    val headline = "%.1f%% body fat".format(estimate.trueFatPct)
    val detail = "%.1f lb · %.1f lb lean · %.1f lb fat".format(
        estimate.trueWeightLb,
        estimate.trueLeanLb,
        estimate.trueFatLb,
    )
    val notes = mutableListOf<String>()
    derived.latestReading?.let { reading ->
        val template = "Scale read %.1f lb at %.1f%%. Its body-fat number is logged, not used — " +
            "the estimate comes from your last DEXA scan carried forward."
        notes += template.format(reading.weightLb, reading.bodyFatPct)
    }
    if (estimate.stale) {
        notes += "Last scan was ${estimate.daysSinceScan} days ago — the lean figure is an " +
            "extrapolation by now."
    }
    if (estimate.clamped) {
        notes += "Projected lean exceeded body weight and was capped. Time for another scan."
    }
    return Triple(headline, detail, notes)
}

/**
 * The headline: the model's own numbers, with the raw scale reading stated beside them and said
 * plainly to be logged rather than used. Draws nothing when there is no estimate — a card
 * reading "—" would be a fourth way of saying zero.
 */
@Composable
private fun compositionCard(derived: Derived) {
    val lines = compositionLines(derived) ?: return
    Panel {
        Text(
            lines.first,
            style = figure(TextRole.Title, FontWeight.SemiBold),
            color = MaterialTheme.colorScheme.onSurface,
        )
        Text(lines.second, style = figure(TextRole.RowTitle), color = MaterialTheme.colorScheme.onSurface)
        lines.third.forEach { note ->
            Text(note, style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
        }
    }
}

/**
 * The cross-check, not the headline: what the scale's own body-fat reading corresponds to under
 * the DEXA offset. Kept because it is what a third scan re-anchors, and because it is the honest
 * place to show the size of the scale's error.
 */
@Composable
private fun calibrationCard(correction: BodyCalibration.Correction?) {
    Panel {
        when (correction) {
            null ->
                Text(
                    "No readings yet",
                    style = text(TextRole.RowTitle),
                    color = MaterialTheme.inkFaint,
                )
            is BodyCalibration.Correction.Uncalibrated -> {
                Text(
                    "${"%.1f".format(correction.raw)}%",
                    style = figure(TextRole.Title, FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Text(
                    "Uncalibrated — log a reading within 24h of a DEXA scan to correct this.",
                    style = text(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                )
            }
            is BodyCalibration.Correction.Corrected -> {
                Text(
                    "${"%.1f".format(correction.value)}%",
                    style = figure(TextRole.Title, FontWeight.SemiBold),
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Text(
                    "Raw reading: ${"%.1f".format(correction.raw)}%" +
                        if (correction.stale) " — calibration is stale" else "",
                    style = text(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                )
            }
        }
    }
}

/** One plotted reading. Oldest first; the date is only ever a label. */
internal data class TrendPoint(val date: LocalDate, val value: Double)

/** Compact: 120dp reads a three-week slope, and it is what lets both charts fit one screen. */
private val CHART_HEIGHT = 120.dp

/**
 * Breathing room inside the plot, all four sides, so the halo on the latest reading is not
 * sliced off by the canvas edge — which it was at 9dp, once the halo was made big enough to be
 * the first thing you see. The frame grew with it, so the plotted area is the height it was.
 */
private val PLOT_INSET = 16.dp

/**
 * Enough to read as a drift along the line rather than as three specks of dust, and no more:
 * they are still texture, still slow, still under a quarter alpha. The line is the data and
 * stays the loudest thing in the frame.
 */
private const val MOTE_COUNT = 20
private const val DRAW_IN_SECONDS = 0.9f

/** Fraction of a second the motes and the border sheen advance per second. */
private const val MOTE_SPEED = 0.05f
private const val SHEEN_SPEED = 0.06f

/** Fraction of the panel's perimeter the sheen covers. */
private const val SHEEN_LENGTH = 0.14f

private val DAY_LABEL: DateTimeFormatter = DateTimeFormatter.ofPattern("d MMM")

/**
 * Seconds since the charts appeared, or null when nothing should move — Reduce Motion, or no
 * readings to draw.
 *
 * Returned as a [State] rather than a read value on purpose. Every consumer reads it inside a
 * draw lambda, so a frame invalidates the *draw* phase only: no composable re-runs, no
 * `derive` re-runs, and the calibration the screen computes once per render stays computed
 * once. Reading it here with `by` would recompose the whole screen thirty times a second.
 */
@Composable
private fun rememberChartPhase(enabled: Boolean): State<Float?> =
    produceState<Float?>(null, enabled) {
        if (!enabled) {
            value = null
            return@produceState
        }
        var start = -1L
        while (true) {
            withInfiniteAnimationFrameMillis { frame ->
                if (start < 0L) start = frame
                value = (frame - start) / 1000f
            }
        }
    }

/**
 * A trend line drawn by hand: a left-to-right draw-on, a gradient area fade under it, a pulsing
 * halo on the latest reading, drifting motes along the path, and a faint sheen travelling the
 * panel's edge.
 *
 * The line, its fill, the motes, the marker and the sheen are all `chartLuminance` and its
 * `chartBloom` pair — the cool cyan that exists for exactly this and is confined to this file.
 * The rules are `outline` and the labels are `inkFaint`. **A body-comp trend is neither heat nor
 * deficit**, so the oxide accent is not available to it; the graphite these used to be drawn in
 * could not glow, which is why the token is new rather than borrowed.
 *
 * Compose twin of ios's `TrendChart` in `BodyCompView.swift`.
 */
@Composable
private fun TrendChart(title: String, unit: String, points: List<TrendPoint>, phase: State<Float?>) {
    val lineColor = MaterialTheme.chartLuminance
    val bloomColor = MaterialTheme.chartBloom
    val ruleColor = MaterialTheme.colorScheme.outline
    Panel(modifier = Modifier.luminousEdge(ruleColor, lineColor, bloomColor, phase)) {
        RuledHeader(title = title, trailing = points.lastOrNull()?.let { label(it.value, unit) })
        if (points.size < 2) {
            // One reading is not a trend, and an empty animated frame would read as a broken
            // chart rather than as a deliberate "nothing to draw yet".
            Text(
                "One reading — no trend yet.",
                style = text(TextRole.Detail),
                color = MaterialTheme.inkFaint,
            )
            return@Panel
        }
        val (lo, hi) = bounds(points)
        Row(verticalAlignment = Alignment.Top) {
            Column(
                Modifier.height(CHART_HEIGHT).width(40.dp),
                horizontalAlignment = Alignment.End,
            ) {
                Text("%.1f".format(hi), style = figure(TextRole.Tick), color = MaterialTheme.inkFaint)
                Spacer(Modifier.weight(1f))
                Text("%.1f".format(lo), style = figure(TextRole.Tick), color = MaterialTheme.inkFaint)
            }
            Spacer(Modifier.width(Space.sm))
            Canvas(modifier = Modifier.fillMaxWidth().height(CHART_HEIGHT)) {
                drawTrend(points, lo, hi, lineColor, bloomColor, ruleColor, phase.value)
            }
        }
        Row(Modifier.fillMaxWidth()) {
            Text(
                points.first().date.format(DAY_LABEL),
                style = text(TextRole.Tick),
                color = MaterialTheme.inkFaint,
            )
            Spacer(Modifier.weight(1f))
            Text(
                points.last().date.format(DAY_LABEL),
                style = text(TextRole.Tick),
                color = MaterialTheme.inkFaint,
            )
        }
    }
}

/** "160.0 lb" and "25.0%" — a percent sign sits against its number, a unit word does not. */
private fun label(value: Double, unit: String): String =
    if (unit == "%") "%.1f".format(value) + unit else "%.1f".format(value) + " " + unit

/**
 * The two values the plot's top and bottom rules stand for. A flat series has no range to
 * divide by, so it is given one and sits mid-frame rather than collapsing onto the bottom rule.
 */
private fun bounds(points: List<TrendPoint>): Pair<Double, Double> {
    val lo = points.minOf { it.value }
    val hi = points.maxOf { it.value }
    return if (hi - lo < 0.1) lo - 0.5 to hi + 0.5 else lo to hi
}

/**
 * Draw-on progress, 0..1 over [DRAW_IN_SECONDS], eased out. A null phase is 1 — under Reduce
 * Motion the chart is simply finished.
 */
private fun drawProgress(phase: Float?): Float {
    if (phase == null) return 1f
    val elapsed = (phase / DRAW_IN_SECONDS).coerceIn(0f, 1f)
    return 1f - (1f - elapsed).pow(3)
}

private fun DrawScope.drawTrend(
    points: List<TrendPoint>,
    lo: Double,
    hi: Double,
    lineColor: Color,
    bloomColor: Color,
    ruleColor: Color,
    phase: Float?,
) {
    val inset = PLOT_INSET.toPx()
    val left = inset
    val right = size.width - inset
    val top = inset
    val bottom = size.height - inset
    val span = (hi - lo).toFloat()

    fun at(index: Int): Offset {
        val fraction = index.toFloat() / (points.size - 1)
        val height = ((points[index].value - lo) / span).toFloat()
        return Offset(left + (right - left) * fraction, bottom - (bottom - top) * height)
    }

    fun along(fraction: Float): Offset {
        val scaled = fraction.coerceIn(0f, 1f) * (points.size - 1)
        val index = scaled.toInt().coerceAtMost(points.size - 2)
        val step = scaled - index
        val (from, to) = at(index) to at(index + 1)
        return Offset(from.x + (to.x - from.x) * step, from.y + (to.y - from.y) * step)
    }

    // The two rules the value labels name. Faint: they orient, they do not compete.
    for (y in listOf(top, bottom)) {
        drawLine(ruleColor, Offset(0f, y), Offset(size.width, y), strokeWidth = 1.dp.toPx())
    }

    val line = Path().apply {
        moveTo(at(0).x, at(0).y)
        for (index in 1 until points.size) lineTo(at(index).x, at(index).y)
    }
    val area = Path().apply {
        addPath(line)
        lineTo(at(points.size - 1).x, size.height)
        lineTo(at(0).x, size.height)
        close()
    }

    // The draw-on is a clip that widens, not a second path: the line's own geometry is never
    // touched, so nothing about the plotted values depends on the animation.
    val progress = drawProgress(phase)
    clipRect(right = size.width * progress) {
        // Strong where it meets the line and gone well before the bottom rule, so the fill
        // reads as light coming off the trace rather than as a filled region.
        drawPath(
            area,
            Brush.verticalGradient(
                0f to lineColor.copy(alpha = 0.30f),
                0.45f to lineColor.copy(alpha = 0.10f),
                1f to Color.Transparent,
                startY = top,
                endY = size.height,
            ),
        )
        // Stacked passes for the glow rather than a blur: `Modifier.blur` is API 31+ and would
        // have to wrap the whole panel in a layer to reach the line inside it. The wide ones
        // carry the colour off the line, the narrow one keeps the trace itself hot.
        val stroke = { width: Float ->
            Stroke(width = width, cap = StrokeCap.Round, join = StrokeJoin.Round)
        }
        drawPath(line, bloomColor.copy(alpha = 0.10f), style = stroke(11.dp.toPx()))
        drawPath(line, bloomColor.copy(alpha = 0.16f), style = stroke(7.dp.toPx()))
        drawPath(line, lineColor.copy(alpha = 0.35f), style = stroke(4.dp.toPx()))
        drawPath(line, lineColor, style = stroke(2.dp.toPx()))

        if (phase != null && progress >= 1f) {
            for (index in 0 until MOTE_COUNT) {
                val travel = (phase * MOTE_SPEED + index.toFloat() / MOTE_COUNT) % 1f
                val spot = along(travel)
                // Fades in and out at both ends of the path so nothing pops at the edges.
                val fade = sin(PI * travel).toFloat()
                val lift = if (index % 2 == 0) -3.5f else 2.5f
                drawCircle(
                    color = lineColor.copy(alpha = 0.10f + 0.18f * fade),
                    radius = (1.1f + 0.7f * fade) * density,
                    center = Offset(spot.x, spot.y + lift * density),
                )
            }
        }
    }

    // The latest reading, marked outside the clip so it arrives with the line rather than
    // being revealed by it.
    val arrival = ((progress - 0.82f) / 0.18f).coerceIn(0f, 1f)
    if (arrival <= 0f) return
    val last = at(points.size - 1)
    val pulse = if (phase == null) 0.5f else 0.5f + 0.5f * sin(phase * 1.5f)
    // This is the latest reading. It gets a wide breathing halo, a hot core and a solid dot on
    // top, so it is the first thing the eye lands on and the rest of the line leads to it.
    val halo = 11.dp.toPx() + 6.dp.toPx() * pulse
    drawCircle(
        brush = Brush.radialGradient(
            listOf(lineColor.copy(alpha = (0.34f + 0.26f * pulse) * arrival), Color.Transparent),
            center = last,
            radius = halo,
        ),
        radius = halo,
        center = last,
    )
    val core = 5.dp.toPx() + 2.dp.toPx() * pulse
    drawCircle(
        brush = Brush.radialGradient(
            listOf(bloomColor.copy(alpha = (0.55f + 0.25f * pulse) * arrival), Color.Transparent),
            center = last,
            radius = core,
        ),
        radius = core,
        center = last,
    )
    drawCircle(bloomColor.copy(alpha = arrival), radius = 3.dp.toPx(), center = last)
}

/**
 * The panel's edge, and the faint sheen travelling round it.
 *
 * An `outline` hairline underneath, so the border is still a border under Reduce Motion, with a
 * short luminous highlight moving round the rounded rect on top: a wide soft pass to carry the
 * colour and a thin bright one to give it an edge. In graphite this was a grey smudge; in
 * `chartLuminance` it is visible, which is also why it is the easiest thing here to overdo — the
 * wide pass stays under a fifth alpha so it never rivals the line. Clipped to the panel, because
 * an unclipped stroke puts a smear on the canvas *outside* the card, which reads as a rendering
 * fault rather than as a sheen.
 */
private fun Modifier.luminousEdge(
    edge: Color,
    glow: Color,
    bloom: Color,
    phase: State<Float?>,
): Modifier =
    drawWithContent {
        drawContent()
        val outline = Path().apply {
            addRoundRect(RoundRect(size.toRect(), CornerRadius(Shape.corner.toPx())))
        }
        drawPath(outline, edge, style = Stroke(width = 1.dp.toPx()))
        val seconds = phase.value ?: return@drawWithContent

        val measure = PathMeasure().apply { setPath(outline, false) }
        val total = measure.length
        val head = (seconds * SHEEN_SPEED) % 1f
        // `getSegment` does not wrap, so a highlight crossing the start is drawn as two.
        val pieces = if (head + SHEEN_LENGTH <= 1f) {
            listOf(head to head + SHEEN_LENGTH)
        } else {
            listOf(head to 1f, 0f to head + SHEEN_LENGTH - 1f)
        }
        clipPath(outline) {
            for ((from, to) in pieces) {
                val piece = Path()
                measure.getSegment(from * total, to * total, piece, true)
                drawPath(
                    piece,
                    bloom.copy(alpha = 0.12f),
                    style = Stroke(width = 5.dp.toPx(), cap = StrokeCap.Round),
                )
                drawPath(
                    piece,
                    glow.copy(alpha = 0.6f),
                    style = Stroke(width = 1.2.dp.toPx(), cap = StrokeCap.Round),
                )
            }
        }
    }

@Composable
private fun trendCard(suggestion: TrendCorrection.Suggestion) {
    Panel {
        Text(suggestion.reason, style = text(TextRole.RowTitle), color = MaterialTheme.colorScheme.onSurface)
        Text(
            "Suggested: ${if (suggestion.deltaKcal > 0) "+" else ""}${suggestion.deltaKcal} kcal/day",
            style = figure(TextRole.Detail),
            color = MaterialTheme.inkFaint,
        )
    }
}

/**
 * Manual entry for a scale reading. Only weight and body fat are required — the other eleven
 * fields on [ScaleLog] are optional, matching the scale's own "Manual Input" screen.
 */
@Composable
private fun ScaleReadingEntrySheet(onSave: (ScaleLog) -> Unit, onCancel: () -> Unit) {
    var weightLb by remember { mutableStateOf("") }
    var bodyFatPct by remember { mutableStateOf("") }

    var bmiPct by remember { mutableStateOf("") }
    var fatFreeWeightLb by remember { mutableStateOf("") }
    var subcutaneousFatPct by remember { mutableStateOf("") }
    var visceralFat by remember { mutableStateOf("") }
    var bodyWaterPct by remember { mutableStateOf("") }
    var skeletalMusclePct by remember { mutableStateOf("") }
    var boneMassLb by remember { mutableStateOf("") }
    var bmrKcal by remember { mutableStateOf("") }
    var muscleMassLb by remember { mutableStateOf("") }
    var proteinPct by remember { mutableStateOf("") }
    var metabolicAge by remember { mutableStateOf("") }

    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = Space.xl)
            .padding(bottom = Space.xxl),
        verticalArrangement = Arrangement.spacedBy(Space.md),
    ) {
        Text("Log Reading", style = text(TextRole.Title, FontWeight.Bold), color = MaterialTheme.colorScheme.onBackground)

        RuledHeader(title = "Required")
        DecimalField("Weight (lb)", weightLb) { weightLb = it }
        DecimalField("Body fat %", bodyFatPct) { bodyFatPct = it }

        RuledHeader(title = "Optional")
        DecimalField("BMI", bmiPct) { bmiPct = it }
        DecimalField("Fat-free weight (lb)", fatFreeWeightLb) { fatFreeWeightLb = it }
        DecimalField("Subcutaneous fat %", subcutaneousFatPct) { subcutaneousFatPct = it }
        DecimalField("Visceral fat", visceralFat) { visceralFat = it }
        DecimalField("Body water %", bodyWaterPct) { bodyWaterPct = it }
        DecimalField("Skeletal muscle %", skeletalMusclePct) { skeletalMusclePct = it }
        DecimalField("Bone mass (lb)", boneMassLb) { boneMassLb = it }
        DecimalField("BMR (kcal)", bmrKcal) { bmrKcal = it }
        DecimalField("Muscle mass (lb)", muscleMassLb) { muscleMassLb = it }
        DecimalField("Protein %", proteinPct) { proteinPct = it }
        DecimalField("Metabolic age", metabolicAge) { metabolicAge = it }

        val weight = weightLb.toDoubleOrNull()
        val fat = bodyFatPct.toDoubleOrNull()
        InstrumentButton(title = "Save") {
            if (weight == null || fat == null) return@InstrumentButton
            val now = LocalDate.now()
            onSave(
                ScaleLog(
                    dayKey = PlanDates.key(now),
                    // A real instant, not start-of-day: `dao.scaleReadings()` orders by it,
                    // so two readings on one day were a coin toss. `dayKey` above is the day
                    // identity; this is only ever "when was it written".
                    stampedAt = Instant.now().toEpochMilli(),
                    weightLb = weight,
                    bodyFatPct = fat,
                    bmiPct = bmiPct.toDoubleOrNull(),
                    fatFreeWeightLb = fatFreeWeightLb.toDoubleOrNull(),
                    subcutaneousFatPct = subcutaneousFatPct.toDoubleOrNull(),
                    visceralFat = visceralFat.toIntOrNull(),
                    bodyWaterPct = bodyWaterPct.toDoubleOrNull(),
                    skeletalMusclePct = skeletalMusclePct.toDoubleOrNull(),
                    boneMassLb = boneMassLb.toDoubleOrNull(),
                    bmrKcal = bmrKcal.toIntOrNull(),
                    muscleMassLb = muscleMassLb.toDoubleOrNull(),
                    proteinPct = proteinPct.toDoubleOrNull(),
                    metabolicAge = metabolicAge.toIntOrNull(),
                    source = "manual",
                ),
            )
        }
        InstrumentButton(title = "Cancel", filled = false, onClick = onCancel)
    }
}

@Composable
private fun DecimalField(label: String, value: String, onChange: (String) -> Unit) {
    Column {
        Text(label, style = text(TextRole.Caption), color = MaterialTheme.inkFaint)
        BasicTextField(
            value = value,
            onValueChange = onChange,
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
            modifier = Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surface, Shape.control)
                .padding(Space.md),
            textStyle = text(TextRole.Body).copy(color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        )
    }
}
