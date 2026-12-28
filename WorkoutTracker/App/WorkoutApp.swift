import SwiftUI
import SwiftData

@main
struct WorkoutTrackerApp: App {
    @UIApplicationDelegateAdaptor(WorkoutNotificationDelegate.self) private var notificationDelegate
    let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(for: Self.schema)
        } catch {
            fatalError("Could not open the workout database: \(error)")
        }
        // Seed before the first frame so the default program is ready on first launch.
        let container = self.container
        MainActor.assumeIsolated {
            do {
                try DefaultPlanSeeder.seedIfNeeded(in: container.mainContext)
                try DefaultPlanSeeder.upgradeVolumeMetadata(in: container.mainContext)
                try PlanPreset.applyIfNeeded(in: container.mainContext)   // one-time sets/reps/weights
                try ExerciseLibrary.linkExistingExercises(in: container.mainContext)
            } catch { assertionFailure("Seeding failed: \(error)") }
        }
    }

    static let schema = Schema([
        AppState.self,
        WorkoutProgram.self, WorkoutTemplate.self, TemplateExercise.self,
        WorkoutSession.self, ExerciseLog.self, SetLog.self,
        PlannedWorkout.self, BodyweightEntry.self,
    ])

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)   // always dark, regardless of the phone's setting
                .tint(Theme.accent)
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(WeeklyReportNotification.preferenceKey) private var weeklyReminderEnabled = false
    @State private var selectedTab = Tab.home
    @State private var restTimer = WorkoutRestTimer()
    @State private var reportReminder = WeeklyReportReminder.shared
    @State private var requestedReportDate: Date?

    private enum Tab { case calendar, home, progress, workouts }

    var body: some View {
        TabView(selection: $selectedTab) {
            CalendarView()
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(Tab.calendar)
            HomeView(onShowWorkouts: { selectedTab = .workouts })
                .tabItem { Label("Home", systemImage: "house") }
                .tag(Tab.home)
            TrainingProgressView(requestedReportDate: $requestedReportDate)
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(Tab.progress)
            WorkoutsView()
                .tabItem { Label("Workouts", systemImage: "dumbbell") }
                .tag(Tab.workouts)
        }
        .environment(restTimer)
        .environment(reportReminder)
        .task { await InstallExpiry.scheduleReminder() }
        .onChange(of: weeklyReminderEnabled, initial: true) { _, enabled in
            reportReminder.update(enabled: enabled)
        }
        .onChange(of: reportReminder.openedReportDate, initial: true) { _, date in
            guard let date else { return }
            selectedTab = .progress
            requestedReportDate = date
            reportReminder.openedReportDate = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && weeklyReminderEnabled { reportReminder.update(enabled: true) }
            // Leaving the app is the last chance to save a copy before iOS may suspend it.
            if phase == .background {
                if context.hasChanges { try? context.save() }
                AutoBackup.runQuietly(context: context)
            }
        }
    }
}
