import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("weightUnit") private var weightUnit = "kg"
    @Query(sort: \WorkoutProgram.createdAt) private var programs: [WorkoutProgram]
    @Query(WorkoutSession.recentCompleted(limit: 30)) private var recent: [WorkoutSession]

    @State private var presentedSession: WorkoutSession?
    @State private var activitySelection: ActivitySelection?
    @State private var referenceDate = Date.now
    @State private var period: WeeklyTrainingSummary.Period = .lastSevenDays
    @State private var metric: WeeklyTrainingSummary.Metric = .sets
    @State private var latestRecord: PersonalRecords.Highlight?

    let onShowWorkouts: () -> Void

    var body: some View {
        NavigationStack {
            List {
                let program = programs.first(where: \.isActive) ?? programs.first
                TodayWorkoutSections(program: program, recent: recent, referenceDate: $referenceDate,
                                     calendar: calendar, onOpenWorkout: openWorkout, onShowWorkouts: onShowWorkouts)

                FirstRunHint(key: "today", title: "Starting a workout",
                             message: "Plan a workout date in Calendar. The optional check-in adjusts your targets for sleep and energy.")

                let volumeWeeks = VolumeCalculator.Weeks(containing: referenceDate, calendar: calendar)
                WeeklyVolumeSection(weeks: volumeWeeks, compact: true)
                    .id(volumeWeeks)

                latestRecordSection

                let interval = period.interval(around: referenceDate, calendar: calendar)
                let comparison = period.comparison(for: interval, calendar: calendar)
                TrainingSections(interval: interval, comparison: comparison, calendar: calendar,
                                 period: $period, metric: $metric) {
                    activitySelection = ActivitySelection(interval: $0, metric: metric)
                }
                .id(interval)

                Section("Recent workouts") {
                    if recent.isEmpty {
                        Text("Finish a workout to see it here.").foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(recent.prefix(5)) { session in
                        WorkoutEntryButton(session: session, action: openWorkout)
                    }
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Today")
            .navigationDestination(item: $activitySelection) {
                ActivityDetailView(selection: $0, onOpenWorkout: openWorkout)
            }
            .fullScreenCover(item: $presentedSession, onDismiss: { referenceDate = .now }) { WorkoutSessionView(session: $0) }
            .onAppear { referenceDate = .now }
            .onChange(of: recent.map(\.id)) { _, _ in referenceDate = .now }
            .task(id: referenceDate) { await refreshLatestRecord(before: referenceDate) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { referenceDate = .now }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                referenceDate = .now
            }
        }
    }

    private func openWorkout(_ session: WorkoutSession) {
        presentedSession = session
    }

    private var latestRecordSection: some View {
        Section("Last personal record") {
            if let record = latestRecord, !record.session.isDeleted, record.session.modelContext != nil {
                let unit = record.kind == .volume ? "\(weightUnit) × reps" : weightUnit
                Button { openWorkout(record.session) } label: {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                        Label(record.exerciseName, systemImage: "trophy.fill")
                            .font(.headline).foregroundStyle(Theme.record)
                        Text("\(record.kind.title) · \(TrainingChartText.value(record.value, unit: unit))")
                            .font(Theme.Typography.digits(.subheadline))
                        Text(record.session.startedAt.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the workout where you set this record")
            } else {
                Text("Beat a previous lift best to see your record here.").foregroundStyle(Theme.secondaryText)
            }
        }
        .listRowBackground(Theme.card)
    }

    private func refreshLatestRecord(before date: Date) async {
        var latest: PersonalRecords.Highlight?
        for exercise in programs.flatMap(\.orderedTemplates).flatMap(\.orderedExercises) {
            if Task.isCancelled { return }
            if let record = PersonalRecords.latest(for: exercise, before: date),
               latest.map({ $0.session.startedAt < record.session.startedAt }) ?? true {
                latest = record
            }
            await Task.yield()
        }
        if !Task.isCancelled { latestRecord = latest }
    }
}

struct WorkoutEntryButton: View {
    let session: WorkoutSession
    let action: (WorkoutSession) -> Void

    var body: some View {
        Button {
            action(session)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                    Text(session.templateNameSnapshot).font(.subheadline.bold())
                    let date = session.startedAt.formatted(date: .abbreviated, time: .shortened)
                    Text(session.isDeload == true ? "Deload · \(date)" : date)
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this workout for editing")
    }
}
