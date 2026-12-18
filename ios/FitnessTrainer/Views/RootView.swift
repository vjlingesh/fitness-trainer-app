import SwiftData
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var plan: PlanStore
    /// The stored ladder rungs, held once here rather than in each screen.
    ///
    /// `PlanStore.catalog` is what every screen reads, and it has to be resolved before the
    /// first one renders — a tab that resolved its own would show the anchor's default rung
    /// while the others showed the real one, and nothing in the UI would say which was which.
    @Query private var ladderStates: [ExerciseProgressState]

    var body: some View {
        TabView(selection: $router.tab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(Router.Tab.today)

            WorkoutView()
                .tabItem { Label("Workout", systemImage: "dumbbell") }
                .tag(Router.Tab.workout)

            BodyView()
                .tabItem { Label("Body", systemImage: "figure.stand") }
                .tag(Router.Tab.body)

            WeekView()
                .tabItem { Label("Week", systemImage: "calendar") }
                .tag(Router.Tab.week)

            // **Five tabs, and that is a constraint rather than a coincidence.** A sixth makes
            // UIKit collapse the last two into its own "More" list — an unstyled system table
            // that showed "Coach" and "More", so the app's own More screen sat one level *below*
            // a screen with the same name. Coach is a row on More now. Anything added here has
            // to displace something or become a row too.
            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
                .tag(Router.Tab.more)
        }
        .tint(Theme.done)
        .onAppear { plan.applyLadderStates(ladderStates) }
        .onChange(of: ladderStates) { _, states in plan.applyLadderStates(states) }
    }
}
