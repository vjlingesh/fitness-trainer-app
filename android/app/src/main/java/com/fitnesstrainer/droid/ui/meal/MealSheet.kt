package com.fitnesstrainer.droid.ui.meal

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.fitnesstrainer.droid.ai.AiSettings
import com.fitnesstrainer.droid.ai.MealEstimate
import com.fitnesstrainer.droid.ai.MealEstimator
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.readDownscaledJpeg
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import kotlinx.coroutines.launch
import java.io.File

/**
 * Log what was actually eaten.
 *
 * A photo is optional and a note alone works — the estimator is told when there is no picture so
 * it says so rather than inventing confidence it has no basis for.
 *
 * **Every number stays editable.** The model's answer is a first draft: it is a small free model
 * guessing at portion and oil from a photograph, and the whole item breakdown exists so a wrong
 * total can be traced to the line that caused it. What gets saved is their numbers; the model's
 * original rides along beside them.
 *
 * **The photo is never stored.** It is downscaled, sent, answered and dropped.
 */
@Composable
fun MealSheet(
    slot: String,
    plannedMeal: String,
    context: MealEstimator.Context,
    onSave: (name: String, edited: MealEstimate, original: MealEstimate?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val androidContext = LocalContext.current
    val settings = remember { AiSettings(androidContext) }
    val scope = rememberCoroutineScope()

    var note by remember { mutableStateOf("") }
    var name by remember { mutableStateOf(plannedMeal) }
    var image by remember { mutableStateOf<ByteArray?>(null) }
    var estimate by remember { mutableStateOf(MealEstimate.EMPTY) }
    var original by remember { mutableStateOf<MealEstimate?>(null) }
    var thinking by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }

    val picker = rememberLauncherForActivityResult(
        ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        // Read, downscale, keep the bytes in memory only.
        image = uri?.let { readDownscaledJpeg(androidContext, it) }
        if (uri != null && image == null) failure = "Couldn't read that photo — type it in instead."
    }

    // The camera writes here, we downscale it into memory, then delete it. It never goes
    // through MediaStore, so a meal photo never lands in the gallery — the whole point of
    // taking it this way rather than opening the system camera app.
    val shot = remember { File(androidContext.cacheDir, "camera").apply { mkdirs() }.let { File(it, "shot.jpg") } }
    val shotUri = remember(shot) {
        FileProvider.getUriForFile(androidContext, "${androidContext.packageName}.fileprovider", shot)
    }
    val camera = rememberLauncherForActivityResult(
        ActivityResultContracts.TakePicture(),
    ) { taken ->
        if (taken) {
            image = readDownscaledJpeg(androidContext, shotUri)
            if (image == null) failure = "Couldn't read that photo — type it in instead."
        }
        // Done with it either way — the bytes are in memory now, or the shot was cancelled.
        shot.delete()
    }

    Column(
        modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Space.xl)
            .padding(bottom = Space.xxl),
        verticalArrangement = Arrangement.spacedBy(Space.md),
    ) {
        Text(
            "Log $slot",
            style = text(TextRole.Title, FontWeight.Bold),
            color = MaterialTheme.colorScheme.onBackground,
        )
        if (plannedMeal.isNotBlank()) {
            Text(
                "Planned: $plannedMeal",
                style = text(TextRole.Detail),
                color = MaterialTheme.inkFaint,
            )
        }

        Field(name, { name = it }, "What was it?")
        Field(note, { note = it }, "Anything the photo can't show — oil, ghee, portion")

        Row(horizontalArrangement = Arrangement.spacedBy(Space.lg)) {
            Text(
                if (image == null) "Take photo" else "Retake",
                style = text(TextRole.Callout, FontWeight.SemiBold),
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier
                    .clickable { camera.launch(shotUri) }
                    .padding(vertical = Space.xs),
            )
            Text(
                if (image == null) "Choose from photos" else "Replace from photos",
                style = text(TextRole.Callout, FontWeight.SemiBold),
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier
                    .clickable {
                        picker.launch(
                            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
                        )
                    }
                    .padding(vertical = Space.xs),
            )
            if (image != null) {
                Text(
                    "not saved",
                    style = text(TextRole.Caption),
                    color = MaterialTheme.inkFaint,
                    modifier = Modifier.padding(top = 3.dp),
                )
            }
        }

        if (settings.hasKey) {
            InstrumentButton(
                title = when {
                    thinking -> "Reading…"
                    original == null -> "Estimate"
                    else -> "Re-estimate with this detail"
                },
                filled = false,
            ) {
                if (thinking) return@InstrumentButton
                val client = settings.client(vision = image != null)
                if (client == null) {
                    failure = "No API key."
                    return@InstrumentButton
                }
                thinking = true
                failure = null
                scope.launch {
                    val previous = original
                    runCatching {
                        client.complete(
                            messages = MealEstimator.messages(
                                note = note,
                                images = listOfNotNull(image),
                                context = context.copy(plannedMeal = plannedMeal),
                                revision = previous?.let {
                                    MealEstimator.Revision(
                                        previous = it,
                                        // What the user changed it to is sent as fact; without it the
                                        // model repeats a mistake already pointed out.
                                        corrected = estimate.takeIf { e -> e != it },
                                        addedDetail = note,
                                    )
                                },
                            ),
                            serializer = MealEstimate.serializer(),
                            schema = MealEstimator.SCHEMA,
                        )
                    }.onSuccess { reply ->
                        estimate = reply.value
                        original = reply.value
                        if (name.isBlank()) name = reply.value.described.take(60)
                    }.onFailure {
                        // Falling back to typing is the point: the AI half is an accelerator,
                        // not a dependency.
                        failure = "${it.message ?: "That didn't work"} — the numbers are still yours to type."
                    }
                    thinking = false
                }
            }
        }

        failure?.let {
            // Ink, not the oxide — the AI half is an accelerator, and it failing is not heat.
            Text(it, style = text(TextRole.Detail), color = MaterialTheme.colorScheme.onSurface)
        }

        if (estimate.described.isNotBlank()) {
            Text(
                estimate.described,
                style = text(TextRole.Body),
                color = MaterialTheme.colorScheme.onSurface,
            )
        }
        if (estimate.uncertainty.isNotBlank()) {
            // Muted: the model's own hedge is routine metadata on a successful estimate, so in
            // the oxide it put the accent on the meal sheet every time the AI answered.
            Text(
                "${estimate.confidence.caption} — ${estimate.uncertainty}",
                style = text(TextRole.Detail),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }

        if (estimate.items.isNotEmpty()) {
            Column(Modifier.padding(top = Space.sm)) {
                RuledHeader(title = "On the plate", trailing = "${estimate.items.size}")
                estimate.items.forEachIndexed { index, item ->
                    if (index > 0) RowRule(inset = 0.dp)
                    Row(
                        Modifier.fillMaxWidth().padding(vertical = Space.sm),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                item.name,
                                style = text(TextRole.RowTitle),
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                            Text(
                                item.portion,
                                style = text(TextRole.Detail),
                                color = MaterialTheme.inkFaint,
                            )
                        }
                        Text(
                            "${item.kcal} kcal",
                            style = figure(TextRole.Caption),
                            color = MaterialTheme.inkFaint,
                        )
                    }
                }
            }
        }

        RuledHeader(title = "Numbers", trailing = "YOURS TO EDIT")
        Number("kcal", estimate.kcal) { estimate = estimate.copy(kcal = it) }
        Number("protein g", estimate.proteinG) { estimate = estimate.copy(proteinG = it) }
        Number("carbs g", estimate.carbsG) { estimate = estimate.copy(carbsG = it) }
        Number("fat g", estimate.fatG) { estimate = estimate.copy(fatG = it) }
        Number("calcium mg", estimate.calciumMg) { estimate = estimate.copy(calciumMg = it) }

        InstrumentButton(title = "Save") {
            onSave(name, estimate, original)
            // The bytes go now rather than when the sheet closes: nothing should be holding a
            // meal photo a moment longer than the estimate needed it.
            image = null
        }
    }
}

@Composable
private fun Field(value: String, onChange: (String) -> Unit, hint: String) {
    Column {
        BasicTextField(
            value = value,
            onValueChange = onChange,
            modifier = Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surface, Shape.control)
                .padding(Space.md),
            textStyle = text(TextRole.Body).copy(color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        )
        if (value.isEmpty()) {
            Text(
                hint,
                style = text(TextRole.Caption),
                color = MaterialTheme.inkFaint,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
    }
}

@Composable
private fun Number(label: String, value: Int, onChange: (Int) -> Unit) {
    var text by remember(value) { mutableStateOf(if (value == 0) "" else value.toString()) }
    Row(
        Modifier.fillMaxWidth().padding(vertical = Space.xs),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label,
            style = com.fitnesstrainer.droid.ui.theme.text(TextRole.Body),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f),
        )
        BasicTextField(
            value = text,
            onValueChange = {
                text = it.filter(Char::isDigit)
                onChange(text.toIntOrNull() ?: 0)
            },
            modifier = Modifier
                .width(88.dp)
                .background(MaterialTheme.colorScheme.surface, Shape.tick)
                .padding(horizontal = Space.sm, vertical = Space.xs),
            textStyle = figure(TextRole.RowTitle, FontWeight.SemiBold)
                .copy(color = MaterialTheme.colorScheme.onSurface, textAlign = TextAlign.End),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
        )
    }
}
