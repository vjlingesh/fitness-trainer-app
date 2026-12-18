package com.fitnesstrainer.droid.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import com.fitnesstrainer.droid.ui.components.InstrumentButton
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text
import java.time.LocalDateTime

/**
 * Change when a timeline row happened. One sheet, two writes, and it says which it is making.
 *
 * A **past** time corrects a fact — [onCorrect] returns false and writes nothing when the pick
 * is refused (a future time, or a time off the day the row happened on). A **future** time
 * moves today's plan via [onMove] and marks nothing done. A booked class ([RetimeTarget.pinned])
 * runs on the studio's clock, so the move is not offered — only the correction, once it's done.
 *
 * The Kotlin twin of `ios/FitnessTrainer/Views/RetimeSheet.swift`. Compose has no wheel picker,
 * so this uses the Material clock face; the two rules are the same.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RetimeSheet(
    target: RetimeTarget,
    now: LocalDateTime,
    onCorrect: (LocalDateTime) -> Boolean,
    onMove: (eventId: String, at: LocalDateTime) -> Unit,
    onRestore: (eventId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val canCorrect = target.done
    val canMove = !target.pinned && !target.done && target.overrideId != null

    val state = rememberTimePickerState(
        initialHour = target.at.hour,
        initialMinute = target.at.minute,
        is24Hour = true,
    )
    var refusal by remember { mutableStateOf<String?>(null) }

    fun picked(): LocalDateTime = target.at.toLocalDate().atTime(state.hour, state.minute)

    Column(
        modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Space.xl)
            .padding(bottom = Space.xxl),
        verticalArrangement = Arrangement.spacedBy(Space.md),
    ) {
        RuledHeader(
            title = target.title,
            trailing = when {
                canCorrect -> "CORRECT WHEN THIS HAPPENED"
                canMove -> "MOVE TODAY'S PLAN"
                else -> null
            },
        )

        if (canCorrect || canMove) {
            TimePicker(state = state)

            refusal?.let {
                // Full ink, not the oxide. A refusal is the sheet declining to record something
                // that cannot be true; nothing is hot and nothing is owed, and the accent
                // saying otherwise is the second meaning that stops the body map reading.
                Text(
                    it,
                    style = text(TextRole.Detail),
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }

            // One override key covers every floating slot, so a day with two of them moves
            // both. Said before the tap, not discovered after it.
            if (canMove && target.overrideId == "home_session") {
                Text(
                    "Moves every unbooked session today — they're placed as a group.",
                    style = text(TextRole.Detail),
                    color = MaterialTheme.inkFaint,
                )
            }

            InstrumentButton(
                title = if (canCorrect) "Correct" else "Move",
                filled = false,
            ) {
                if (canCorrect) {
                    val p = picked()
                    if (p > now || !onCorrect(p)) {
                        refusal = "That hasn't happened yet — a correction can't be in the future, " +
                            "and it can't land on another day."
                        return@InstrumentButton
                    }
                } else if (target.overrideId != null) {
                    onMove(target.overrideId, picked())
                }
            }

            // Gated on !pinned alone, not canMove: a since-ticked row that was moved can still
            // be restored even though canMove (which also needs !done) is false by then.
            // Clearing a day that was never overridden is a harmless no-op.
            if (!target.pinned && target.overrideId != null) {
                InstrumentButton(title = "Restore planned time", filled = false) {
                    onRestore(target.overrideId)
                }
            }
        } else {
            Text(
                if (target.pinned) {
                    "This is a booked class, so it runs on the studio's clock rather than this " +
                        "one. Tick it once it's happened and the time can be corrected."
                } else {
                    "This one can't be moved — the plan places it relative to when you wake " +
                        "rather than at a set time. Tick it once it's happened and the time can " +
                        "be corrected."
                },
                style = text(TextRole.Body),
                color = MaterialTheme.inkFaint,
            )
        }
    }
}
