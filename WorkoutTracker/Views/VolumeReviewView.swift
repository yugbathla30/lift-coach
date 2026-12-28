import SwiftData
import SwiftUI

struct VolumeReviewView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.calendar) private var calendar
    @Query(sort: \WorkoutProgram.createdAt) private var programs: [WorkoutProgram]
    @Query private var sessions: [WorkoutSession]
    @State private var updateError: String?
    private var targets = VolumeTargets()
    let weeks: VolumeCalculator.Weeks

    init(weeks: VolumeCalculator.Weeks) {
        self.weeks = weeks
        let start = weeks.lastWeek.start
        let end = weeks.thisWeek.end
        _sessions = Query(filter: #Predicate<WorkoutSession> {
            $0.completedAt != nil && $0.startedAt >= start && $0.startedAt < end
        })
    }

    var body: some View {
        List {
            if let program = programs.first(where: \.isActive) ?? programs.first {
                let week = weeks.nextWeek.start.formatted(.dateTime.day().month(.abbreviated))
                Section {
                    LabeledContent("Week of \(week)", value: program.name)
                }
                .listRowBackground(Theme.card)
                review(for: program)
            } else {
                ContentUnavailableView("No workout program", systemImage: "dumbbell")
                    .listRowBackground(Theme.card)
            }
        }
        .themedList()
        .navigationTitle("Volume review")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t apply set changes", isPresented: Binding(
            get: { updateError != nil }, set: { if !$0 { updateError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(updateError ?? "")
        }
    }

    @ViewBuilder private func review(for program: WorkoutProgram) -> some View {
        let key = PlanDay.key(for: weeks.nextWeek.start, calendar: calendar)
        if program.weeklySetTargets[key] != nil {
            Label("Set changes accepted for this week", systemImage: "checkmark.circle")
                .listRowBackground(Theme.card)
        } else {
            let bands = targets.bands
            let changes = VolumeReviewService.suggest(for: program, from: sessions, weeks: weeks, bands: bands)
            if changes.isEmpty {
                ContentUnavailableView("No set changes suggested", systemImage: "chart.bar.xaxis",
                                       description: Text("Suggestions use this week’s exercise feedback and readiness check-ins."))
                    .listRowBackground(Theme.card)
            } else {
                let exercises = program.orderedTemplates.flatMap(\.orderedExercises)
                Section {
                    ForEach(changes) { change in
                        if let exercise = exercises.first(where: { $0.id == change.id }) {
                            changeRow(change, exercise: exercise)
                        }
                    }
                } header: {
                    Text("Suggested changes")
                } footer: {
                    Text("These set counts apply to workouts dated in that week.")
                }
                .listRowBackground(Theme.card)
                Section {
                    Button {
                        apply(changes, for: program)
                    } label: {
                        Text("Apply to next week").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.primaryAction)
                    .listRowBackground(Theme.clear)
                }
            }
        }
    }

    private func changeRow(_ change: VolumeAdjuster.Change, exercise: TemplateExercise) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text(exercise.name).font(.headline)
            if let day = exercise.template {
                Text("\(day.name) · \(change.muscle.displayName)")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Text("\(change.oldSets) → \(change.newSets) working sets").monospacedDigit()
            Text(change.reason.label).font(.subheadline).foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, Theme.Spacing.xSmall)
        .accessibilityElement(children: .combine)
    }

    private func apply(_ changes: [VolumeAdjuster.Change], for program: WorkoutProgram) {
        do {
            try VolumeReviewService.accept(changes, for: program, week: weeks.nextWeek, calendar: calendar, in: context)
            AutoBackup.runQuietly(context: context)
        } catch {
            updateError = error.localizedDescription
        }
    }
}
