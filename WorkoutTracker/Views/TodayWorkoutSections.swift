import SwiftData
import SwiftUI

struct TodayWorkoutSections: View {
    @AppStorage(WorkoutCheckInSettings.readinessKey) private var offersCheckIn = true
    @AppStorage(DeloadSettings.intervalKey) private var intervalWeeks = FatigueMonitor.defaultIntervalWeeks
    @Query(WorkoutSession.openWorkout) private var openSessions: [WorkoutSession]
    @Query private var plans: [PlannedWorkout]
    @Binding private var referenceDate: Date
    @State private var guidance: Guidance?

    let program: WorkoutProgram?
    let recent: [WorkoutSession]
    let calendar: Calendar
    let onOpenWorkout: (WorkoutSession) -> Void
    let onShowWorkouts: () -> Void

    init(program: WorkoutProgram?, recent: [WorkoutSession], referenceDate: Binding<Date>, calendar: Calendar,
         onOpenWorkout: @escaping (WorkoutSession) -> Void, onShowWorkouts: @escaping () -> Void) {
        self.program = program
        self.recent = recent
        self.calendar = calendar
        self.onOpenWorkout = onOpenWorkout
        self.onShowWorkouts = onShowWorkouts
        _referenceDate = referenceDate

        let day = PlanDay.key(for: referenceDate.wrappedValue, calendar: calendar)
        if let programID = program?.id {
            var descriptor = FetchDescriptor<PlannedWorkout>(predicate: #Predicate {
                $0.day == day && $0.programID == programID
            })
            descriptor.fetchLimit = 1
            _plans = Query(descriptor)
        } else {
            _plans = Query(filter: #Predicate<PlannedWorkout> { _ in false })
        }
    }

    var body: some View {
        let open = openSessions.first
        // Once today's plan is logged, suggest what follows it.
        let plan = plans.first.flatMap { $0.completedSession(in: recent, calendar: calendar) == nil ? $0 : nil }
        let suggestion = program.flatMap { program in
            SplitScheduler.suggestion(for: program, on: referenceDate, plan: plan, after: recent.first {
                $0.startedAt < referenceDate && $0.template?.program?.id == program.id
            }, calendar: calendar)
        }
        let upcoming = open?.template ?? suggestion?.template
        let request = GuidanceRequest(date: referenceDate, programID: program?.id, templateID: upcoming?.id,
                                      intervalWeeks: intervalWeeks)
        let current = guidance.flatMap { $0.request.matches(request) ? $0 : nil }

        Section {
            workoutCard(open: open, suggestion: suggestion)
                .task(id: request) { await refreshGuidance(for: request, upcoming: upcoming) }
        }
        .listRowBackground(Theme.card)

        if let program, program.deloadWeek(at: referenceDate) != nil || current?.deload != nil {
            DeloadSection(program: program, referenceDate: $referenceDate, assessment: current?.deload)
        }

        let plateaus = (current?.plateaus ?? []).filter { !$0.exercise.isDeleted && $0.exercise.modelContext != nil }
        if !plateaus.isEmpty {
            Section("Plateau") {
                ForEach(plateaus) { plateau in
                    NavigationLink {
                        LiftProgressView(exercise: plateau.exercise, onOpenWorkout: onOpenWorkout)
                    } label: {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                            Label(plateau.exercise.name, systemImage: "chart.line.flattrend.xyaxis")
                                .font(.headline)
                            Text(plateau.message)
                                .font(.subheadline).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    @ViewBuilder
    private func workoutCard(open: WorkoutSession?, suggestion: SplitScheduler.Suggestion?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.large) {
            if let open {
                workoutTitle(open.templateNameSnapshot, status: "Workout in progress")
                Button { onOpenWorkout(open) } label: {
                    Label("Resume workout", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.primaryAction)
            } else if let suggestion {
                let template = suggestion.template
                workoutTitle(template.name, status: status(for: suggestion))
                if template.isReadyToLog {
                    StartWorkoutButton(template: template, onStart: onOpenWorkout) {
                        Label(offersCheckIn ? "Check in & start" : "Start workout", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.primaryAction)
                    if offersCheckIn {
                        StartWorkoutButton(template: template, quickStart: true, onStart: onOpenWorkout) {
                            Text("Quick start").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.secondaryAction)
                        .accessibilityHint("Starts this workout immediately")
                    }
                } else {
                    NavigationLink {
                        TemplateEditorView(template: template)
                    } label: {
                        Label(template.exercises.isEmpty ? "Add exercises" : "Set up exercises",
                              systemImage: "slider.horizontal.3")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.secondaryAction)
                }
            } else {
                workoutTitle("No workout days", status: "Next workout")
                Text(program == nil ? "Restore a program in Workouts to get started."
                     : "Add a day and its exercises in Workouts to get started.")
                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
                Button(action: onShowWorkouts) {
                    Label("Open Workouts", systemImage: "dumbbell")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.secondaryAction)
            }
        }
        .padding(.vertical, Theme.Spacing.medium)
    }

    private func workoutTitle(_ title: String, status: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
            Text(status).font(.subheadline).foregroundStyle(Theme.secondaryText)
            Text(title).font(.title2.bold())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func status(for suggestion: SplitScheduler.Suggestion) -> String {
        let doneToday = recent.contains {
            $0.template?.id == suggestion.template.id && calendar.isDate($0.startedAt, inSameDayAs: referenceDate)
        }
        if doneToday { return "Completed today" }
        switch suggestion.source {
        case .plan: return "Planned for today"
        case .weekday: return "Assigned for today"
        case .rotation: return "Next in your rotation"
        }
    }

    private func refreshGuidance(for request: GuidanceRequest, upcoming: WorkoutTemplate?) async {
        var deload: FatigueMonitor.Assessment?
        if let program, !program.templates.isEmpty, program.deloadWeek(at: request.date) == nil {
            let assessment = DeloadService.assess(program, on: request.date, calendar: calendar,
                                                  intervalWeeks: request.intervalWeeks)
            if assessment.recommendsDeload { deload = assessment }
        }

        var plateaus: [PlateauRow] = []
        for exercise in upcoming?.orderedExercises ?? [] {
            if Task.isCancelled { return }
            if exercise.microDeloadRequestedAt != nil {
                plateaus.append(.init(exercise: exercise, message: "One-session deload queued"))
            } else if exercise.logs.count > PlateauDetector.exposureCount,
                      let plateau = PlateauDetector.detect(in: exercise.liftPerformances(before: request.date),
                                                           repRange: exercise.prescription.repRange) {
                let range = plateau.suggestedRepRange
                plateaus.append(.init(exercise: exercise,
                                      message: "Estimated 1RM has stalled. Try \(range.lowerBound)–\(range.upperBound) reps."))
            }
            await Task.yield()
        }
        if !Task.isCancelled { guidance = Guidance(request: request, deload: deload, plateaus: plateaus) }
    }

    private struct GuidanceRequest: Hashable {
        let date: Date
        let programID: UUID?
        let templateID: UUID?
        let intervalWeeks: Int

        /// Guidance for an earlier moment stays on screen until its refresh finishes.
        func matches(_ other: Self) -> Bool {
            programID == other.programID && templateID == other.templateID && intervalWeeks == other.intervalWeeks
        }
    }

    private struct Guidance {
        let request: GuidanceRequest
        let deload: FatigueMonitor.Assessment?
        let plateaus: [PlateauRow]
    }

    private struct PlateauRow: Identifiable {
        let exercise: TemplateExercise
        let message: String
        let id: UUID

        init(exercise: TemplateExercise, message: String) {
            self.exercise = exercise
            self.message = message
            id = exercise.id
        }
    }
}
