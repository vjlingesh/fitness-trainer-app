package com.fitnesstrainer.droid.ui.meal

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.engine.MealChoice
import com.fitnesstrainer.droid.plan.Meal
import com.fitnesstrainer.droid.ui.components.RowRule
import com.fitnesstrainer.droid.ui.components.RuledHeader
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/**
 * Something else for this slot.
 *
 * A curated list, not a search and not an estimate: every number here was written in the
 * catalog, so this works with no network, no API key and no allowance left. Picking one logs
 * it as the meal for that slot.
 *
 * Ordered by what fits what is *left* in the day, and each row says what taking it costs
 * against the planned meal — because a swap that quietly costs 200 kcal is how a day gets
 * broken by a decision that felt small.
 */
@Composable
fun AlternatesSheet(
    slot: String,
    planned: Meal?,
    options: List<MealChoice.Option>,
    onPick: (Meal) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Space.xl)
            .padding(bottom = Space.xxl),
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Text(
            "Something else for $slot",
            style = text(TextRole.Title, FontWeight.Bold),
            color = MaterialTheme.colorScheme.onBackground,
        )
        planned?.let {
            Text(
                "Instead of ${it.name} · ${it.kcal} kcal, ${it.nutrients.macros.protein} g protein",
                style = text(TextRole.Detail),
                color = MaterialTheme.inkFaint,
            )
        }

        if (options.isEmpty()) {
            Text(
                "Nothing else written down for this slot yet.",
                style = text(TextRole.Body),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            return@Column
        }

        RuledHeader(title = "Options", trailing = "${options.size}")
        options.forEachIndexed { index, option ->
            if (index > 0) RowRule(inset = 0.dp)
            Column(
                Modifier
                    .fillMaxWidth()
                    .clickable { onPick(option.meal) }
                    .padding(vertical = Space.md),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        option.meal.name,
                        style = text(TextRole.RowTitle, FontWeight.Medium),
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        "${option.meal.kcal} kcal · ${option.meal.nutrients.macros.protein}p",
                        style = figure(TextRole.Caption),
                        color = MaterialTheme.inkFaint,
                    )
                }
                // What choosing it costs, and only when that is worth saying.
                option.caption?.let {
                    Text(it, style = text(TextRole.Caption), color = MaterialTheme.inkFaint)
                }
                if (option.meal.tags.isNotEmpty()) {
                    Text(
                        option.meal.tags.joinToString(" · "),
                        style = text(TextRole.Caption),
                        color = MaterialTheme.inkFaint,
                    )
                }
                option.meal.items.forEach {
                    Text("· $it", style = text(TextRole.Detail), color = MaterialTheme.inkFaint)
                }
                option.meal.method.takeIf { it.isNotBlank() }?.let {
                    Text(
                        it,
                        style = text(TextRole.Detail),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
            }
        }
    }
}
