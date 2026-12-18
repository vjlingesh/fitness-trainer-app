package com.fitnesstrainer.droid.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.fitnesstrainer.droid.ui.theme.Shape
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.figure
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.labelStyle
import com.fitnesstrainer.droid.ui.theme.text

/**
 * The vocabulary every screen is built from. Structure comes from alignment and hairlines, so
 * there are no nested containers here — one [Panel] per screen at most.
 */

/**
 * Screen scaffold: canvas colour, a left-aligned title block, and scrolling content.
 *
 * Takes a [LazyListScope] rather than a plain composable so screens keep lazy scrolling. The
 * iOS twin wraps a `ScrollView`, which is the same intent — Compose just wants the list to
 * know its own items.
 */
@Composable
fun Screen(
    title: String,
    subtitle: String? = null,
    modifier: Modifier = Modifier,
    content: LazyListScope.() -> Unit,
) {
    Box(
        modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
    ) {
        LazyColumn(
            contentPadding = PaddingValues(
                start = Space.xl,
                end = Space.xl,
                top = Space.sm,
                bottom = Space.xxl,
            ),
            verticalArrangement = Arrangement.spacedBy(Space.lg),
        ) {
            item {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        title,
                        style = text(TextRole.Display, FontWeight.Bold),
                        color = MaterialTheme.colorScheme.onBackground,
                    )
                    if (!subtitle.isNullOrBlank()) {
                        Text(
                            subtitle,
                            style = text(TextRole.Callout),
                            color = MaterialTheme.inkFaint,
                        )
                    }
                }
            }
            content()
        }
    }
}

/** The single card a screen is allowed. */
@Composable
fun Panel(
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surface, Shape.panel)
            .padding(Space.lg),
        verticalArrangement = Arrangement.spacedBy(Space.sm),
        content = content,
    )
}

/** A section label with a hairline running to the right edge. */
@Composable
fun RuledHeader(
    title: String,
    trailing: String? = null,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(Space.sm),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title.uppercase(), style = labelStyle())
        Box(
            Modifier
                .weight(1f)
                .height(1.dp)
                .background(MaterialTheme.colorScheme.outline),
        )
        if (trailing != null) {
            Text(
                trailing,
                style = figure(TextRole.Micro, FontWeight.SemiBold),
                color = MaterialTheme.inkFaint,
            )
        }
    }
}

/** Hairline between rows, inset to the text column so tick boxes form a clean edge. */
@Composable
fun RowRule(modifier: Modifier = Modifier, inset: Dp = 34.dp) {
    Box(
        modifier
            .fillMaxWidth()
            .padding(start = inset)
            .height(1.dp)
            .background(MaterialTheme.colorScheme.outline),
    )
}
