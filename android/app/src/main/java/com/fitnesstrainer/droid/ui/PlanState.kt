package com.fitnesstrainer.droid.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.fitnesstrainer.droid.plan.Plan
import com.fitnesstrainer.droid.plan.PlanRepository
import java.time.LocalDate

/** The bundled plan, or the failure — a missing asset is a build mistake worth showing. */
@Composable
fun rememberPlan(): Result<Plan> {
    val context = LocalContext.current
    return remember { runCatching { PlanRepository.plan(context) } }
}

/**
 * A screen's "today" is state, re-stamped when the app comes back to the foreground *and*
 * when the screen appears — a tab first opened days after launch never sees a lifecycle
 * event, which is what would otherwise freeze a screen on the launch date.
 */
@Composable
fun rememberToday(): LocalDate {
    var today by remember { mutableStateOf(LocalDate.now()) }
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        today = LocalDate.now()
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) today = LocalDate.now()
        }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }
    return today
}
