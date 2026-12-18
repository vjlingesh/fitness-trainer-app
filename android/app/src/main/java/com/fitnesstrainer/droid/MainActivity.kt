package com.fitnesstrainer.droid

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Accessibility
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.FitnessCenter
import androidx.compose.material.icons.filled.Forum
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Today
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.ShortNavigationBar
import androidx.compose.material3.ShortNavigationBarItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import com.fitnesstrainer.droid.reminders.NotificationChannels
import com.fitnesstrainer.droid.reminders.ReminderSync
import com.fitnesstrainer.droid.ui.screens.BodyScreen
import com.fitnesstrainer.droid.ui.screens.CoachScreen
import com.fitnesstrainer.droid.ui.screens.MoreScreen
import com.fitnesstrainer.droid.ui.screens.TodayScreen
import com.fitnesstrainer.droid.ui.screens.WeekScreen
import com.fitnesstrainer.droid.ui.screens.WorkoutScreen
import com.fitnesstrainer.droid.ui.theme.LocalThemeMode
import com.fitnesstrainer.droid.ui.theme.TrainerTheme
import com.fitnesstrainer.droid.ui.theme.rememberThemeMode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    /**
     * The `POST_NOTIFICATIONS` dialog, asked on launch until it is granted.
     *
     * There is no in-app re-ask loop and no nagging: Android itself shows the real dialog twice
     * and auto-denies after that, so a launcher round-trip on later launches is silent. The
     * result is deliberately ignored, because a denial changes nothing about the arming pass —
     * the alarms are still scheduled, they simply have nothing to show. `MoreScreen` says so in
     * a line rather than asking again.
     */
    private val askNotifications =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)

        // Before any reminder can be posted, and idempotent — an existing channel keeps
        // whatever importance the user last set it to.
        NotificationChannels.ensure(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        }

        setContent {
            // Remembered here, above the app's one TrainerTheme call, and handed down as the
            // same state object rather than re-read per screen — see LocalThemeMode. The
            // resolved boolean is what TrainerTheme provides as LocalIsDark, which is where the
            // body map's heat ramp and every ink weight get their answer.
            val themeMode = rememberThemeMode()
            TrainerTheme(darkTheme = themeMode.value.resolveDark(isSystemInDarkTheme())) {
                CompositionLocalProvider(LocalThemeMode provides themeMode) { AppScaffold() }
            }
        }
    }

    /**
     * Rebuild the reminder queue on every foreground, not only when the day has turned over.
     *
     * The day-changed gate exists and is tested, and this deliberately does not use it. Armed
     * requests stay rewritable until they fire, and that promise is only worth anything if
     * something rewrites them: a dose ticked at 10:30 has to take its own afternoon banner back,
     * and a morning tapped at 06:00 has to cancel the 06:30 nudge that exists to ask for it.
     * Gated on the day, neither would happen until midnight. Same posture as ios, which
     * reschedules on `scenePhase` rather than on a date change.
     *
     * The pass is a Room read and seven planner days, which is what `TodayScreen` already does
     * per composition — so the cost of dropping the gate is one more of something the app does
     * on every foreground anyway. What it does not cover is a tick made while the app stays
     * open: that queue is rewritten at the next foreground, not at the tap.
     *
     * Deliberately lazy rather than a background job: `WorkManager` and foreground services are
     * as undependable here as `BGAppRefreshTask` was on ios — Doze, App Standby and OEM battery
     * managers on a sideloaded build.
     *
     * Hooked on the Activity rather than in `rememberToday`, which every screen calls: this has
     * one answer per foreground, not one per tab.
     */
    override fun onResume() {
        super.onResume()
        lifecycleScope.launch(Dispatchers.IO) { ReminderSync.rebuild(applicationContext) }
    }
}

enum class Tab(val route: String, val label: String, val icon: ImageVector) {
    Today("today", "Today", Icons.Filled.Today),
    Workout("workout", "Workout", Icons.Filled.FitnessCenter),
    Week("week", "Week", Icons.Filled.CalendarMonth),
    Body("body", "Body", Icons.Filled.Accessibility),
    Coach("coach", "Coach", Icons.Filled.Forum),
    More("more", "More", Icons.Filled.MoreHoriz),
}

@Composable
fun AppScaffold() {
    val nav = rememberNavController()
    val entry by nav.currentBackStackEntryAsState()
    val current = entry?.destination

    Scaffold(
        bottomBar = {
            ShortNavigationBar {
                Tab.entries.forEach { tab ->
                    ShortNavigationBarItem(
                        selected = current?.hierarchy?.any { it.route == tab.route } == true,
                        onClick = {
                            nav.navigate(tab.route) {
                                popUpTo(nav.graph.findStartDestination().id) { saveState = true }
                                launchSingleTop = true
                                restoreState = true
                            }
                        },
                        icon = { Icon(tab.icon, contentDescription = null) },
                        label = { Text(tab.label) },
                    )
                }
            }
        },
    ) { padding ->
        NavHost(
            navController = nav,
            startDestination = Tab.Today.route,
            modifier = Modifier.padding(padding),
        ) {
            composable(Tab.Today.route) { TodayScreen() }
            composable(Tab.Workout.route) { WorkoutScreen() }
            composable(Tab.Week.route) { WeekScreen() }
            composable(Tab.Body.route) { BodyScreen() }
            composable(Tab.Coach.route) { CoachScreen() }
            composable(Tab.More.route) { MoreScreen() }
        }
    }
}
