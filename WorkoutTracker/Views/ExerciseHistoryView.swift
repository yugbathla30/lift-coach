import SwiftUI
import Charts

struct ExerciseHistoryView: View {
    @ScaledMetric(relativeTo: .caption) private var chartScale: CGFloat = 1
    let exercise: TemplateExercise

    var body: some View {
        // Tabs keep their screens open, so this can outlive a delete or restore made in another tab.
        if exercise.isDeleted || exercise.modelContext == nil {
            ContentUnavailableView("Exercise unavailable", systemImage: "dumbbell")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        let progress = exercise.progress
        List {
            if exercise.trackingMode.usesLoad {
                historyLine("Top weight", points: progress.weightHistory, unit: WeightFormat.unit,
                            emptyMessage: "No loads recorded for this exercise.")
            }
            if exercise.trackingMode.usesReps {
                Section("Total reps per session") {
                    let points = progress.repHistory
                    if points.isEmpty {
                        Text("No reps recorded for this exercise.").foregroundStyle(Theme.secondaryText)
                    } else {
                        Chart(points.indices, id: \.self) { index in
                            let (date, reps) = points[index]
                            BarMark(x: .value("Date", date), y: .value("Reps", reps))
                                .foregroundStyle(Theme.accent)
                                .accessibilityLabel(date.formatted(date: .abbreviated, time: .omitted))
                                .accessibilityValue("\(reps) reps")
                        }
                        .frame(height: 140 * chartScale)
                        .accessibilityLabel("Total reps by workout")
                    }
                }
                .listRowBackground(Theme.card)
                historyLine("Average reps in reserve", points: progress.rirHistory, unit: "reps in reserve",
                            emptyMessage: "Log reps in reserve to see your average effort here.")
            }

            Section("Sessions") {
                if progress.sessions.isEmpty {
                    Text("Finish a workout with this exercise to start its history.")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(progress.sessions) { s in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                        Text(s.date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline.bold())
                        if let name = s.exerciseName, name != exercise.name {
                            Text(name).font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                        Text(s.setsDescription).font(Theme.Typography.digits(.callout))
                        HStack(spacing: Theme.Spacing.large) {
                            Text("\(s.completedSets) sets")
                            if s.volume > 0 { Text("Vol \(WeightFormat.string(s.volume))") }
                            if let r = s.averageRIR { Text("RIR \(r.formatted(.number.precision(.fractionLength(1))))") }
                        }
                        .font(Theme.Typography.digits(.caption)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle(exercise.name)
    }

    private func historyLine(_ title: String, points: [(Date, Double)], unit: String,
                             emptyMessage: String) -> some View {
        Section(title) {
            if points.isEmpty {
                Text(emptyMessage).foregroundStyle(Theme.secondaryText)
            } else {
                Chart(points.indices, id: \.self) { index in
                    let (date, value) = points[index]
                    LineMark(x: .value("Date", date), y: .value(title, value))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    PointMark(x: .value("Date", date), y: .value(title, value))
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel(date.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue(TrainingChartText.value(value, unit: unit))
                }
                .frame(height: 150 * chartScale)
                .accessibilityLabel("\(title) by workout")
            }
        }
        .listRowBackground(Theme.card)
    }
}
