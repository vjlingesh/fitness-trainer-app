package com.fitnesstrainer.droid.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import com.fitnesstrainer.droid.ui.theme.Space
import com.fitnesstrainer.droid.ui.theme.TextRole
import com.fitnesstrainer.droid.ui.theme.inkFaint
import com.fitnesstrainer.droid.ui.theme.text

/** A missing or unreadable `plan.json` is a build mistake — say so instead of showing blank. */
@Composable
fun PlanError(cause: Throwable, modifier: Modifier = Modifier) {
    Column(
        modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .padding(Space.xl),
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Text(
            "No plan bundled",
            style = text(TextRole.Title, FontWeight.SemiBold),
            color = MaterialTheme.colorScheme.onBackground,
        )
        Text(
            "Run `make android-export` in the repo, then rebuild.",
            style = text(TextRole.Body),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(
            cause.message ?: cause::class.java.simpleName,
            style = text(TextRole.Detail),
            color = MaterialTheme.inkFaint,
        )
    }
}
