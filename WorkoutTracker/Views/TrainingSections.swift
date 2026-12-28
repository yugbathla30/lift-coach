import Charts
import SwiftData
import SwiftUI

struct TrainingSections: View {
    @Query private var sessions: [WorkoutSession]
    @AppStorage("weightUnit") private var weightUnit = "kg"
    @Binding var period: WeeklyTrainingSummary.Period
    @Binding var metric: WeeklyTrainingSummary.Metric
    let interval: DateInterval
    let comparison: DateInterval
    let calendar: Calendar
    let onSelectBucket: (DateInterval) -> Void

    init(interval: DateInterval, comparison: DateInterval, calendar: Calendar,
         period: Binding<WeeklyTrainingSummary.Period>, metric: Binding<WeeklyTrainingSummary.Metric>,
         onSelectBucket: @escaping (DateInterval) -> Void) {
        self.interval = interval
        self.comparison = comparison
        self.calendar = calendar
        self.onSelectBucket = onSelectBucket
        _period = period
        _metric = metric
        let start = comparison.start
        let end = interval.end
        _sessions = Query(filter: #Predicate<WorkoutSession> {
            $0.startedAt >= start && $0.startedAt < end && $0.completedAt != nil
        })
    }

    var body: some View {
        let current = WeeklyTrainingSummary(sessions: sessions, interval: interval, calendar: calendar)
        let previous = WeeklyTrainingSummary(sessions: sessions, interval: comparison, calendar: calendar)
        Section("Training overview") {
            Picker("Period", selection: $period) {
                ForEach(WeeklyTrainingSummary.Period.allCases) { Text($0.rawValue).tag($0) }
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                Text(TrainingChartText.dates(interval, calendar: calendar)).font(.subheadline.weight(.semibold))
                Text("Compared with \(TrainingChartText.dates(comparison, calendar: calendar))")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            OverviewStat(title: "Training days",
                         value: "\(current.trainingDays) · \(TrainingChartText.workouts(current.workoutCount))",
                         change: TrainingChartText.change(Double(current.trainingDays), from: Double(previous.trainingDays),
                                                          unit: "days"))
            OverviewStat(title: "Working sets", value: "\(current.total.workingSets)",
                         change: TrainingChartText.change(Double(current.total.workingSets),
                                                          from: Double(previous.total.workingSets), unit: "sets"))
            OverviewStat(title: "Lifting volume",
                         value: TrainingChartText.value(current.total.volume, unit: "\(weightUnit) × reps"),
                         change: TrainingChartText.change(current.total.volume, from: previous.total.volume,
                                                          unit: "\(weightUnit) × reps"))
        }
        .listRowBackground(Theme.card)

        Section("Activity") {
            Picker("Measure", selection: $metric) {
                ForEach(WeeklyTrainingSummary.Metric.allCases) { Text($0.rawValue).tag($0) }
            }
            ActivityChart(buckets: current.buckets(for: period), daily: period.daysPerBucket == 1, calendar: calendar,
                          metric: metric, weightUnit: weightUnit, onSelect: onSelectBucket)
        }
        .listRowBackground(Theme.card)

        Section("Sets by primary muscle") {
            MuscleBreakdown(current: current.muscleTotals, previous: previous.muscleTotals)
        }
        .listRowBackground(Theme.card)
    }
}

private struct OverviewStat: View {
    let title: String
    let value: String
    let change: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
            LabeledContent(title) {
                Text(value).font(Theme.Typography.digits(.body.weight(.semibold)))
            }
            Text(change).font(.footnote).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ActivityChart: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let buckets: [WeeklyTrainingSummary.Bucket]
    let daily: Bool
    let calendar: Calendar
    let metric: WeeklyTrainingSummary.Metric
    let weightUnit: String
    let onSelect: (DateInterval) -> Void

    var body: some View {
        if !buckets.contains(where: { (metric.value(in: $0) ?? 0) > 0 }) {
            Text(emptyMessage).foregroundStyle(Theme.secondaryText)
            if buckets.contains(where: { !$0.sessions.isEmpty }) {
                DisclosureGroup("Activity totals") { totals }
            }
        } else if !textSize.isAccessibilitySize {
            Chart {
                ForEach(buckets.indices, id: \.self) { index in
                    let bucket = buckets[index]
                    if let value = metric.value(in: bucket) {
                        BarMark(x: .value("Date", String(index)), y: .value(metric.rawValue, chartValue(value)))
                            .foregroundStyle(Theme.accent.gradient)
                            .accessibilityLabel(TrainingChartText.dates(bucket.interval, calendar: calendar))
                            .accessibilityValue(TrainingChartText.activity(metric, bucket: bucket, weightUnit: weightUnit))
                    }
                }
            }
            .chartXScale(domain: buckets.indices.map(String.init))
            .chartXAxis {
                let indices = daily || buckets.count <= 4 ? Array(buckets.indices) : Array(buckets.indices.filter { $0.isMultiple(of: 2) })
                AxisMarks(values: indices.map(String.init)) { tick in
                    AxisGridLine()
                    AxisValueLabel {
                        if let key = tick.as(String.self), let index = Int(key), buckets.indices.contains(index) {
                            let date = buckets[index].date
                            Text(daily ? date.formatted(.dateTime.weekday(.abbreviated))
                                 : date.formatted(.dateTime.month(.abbreviated).day()))
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .chartYAxisLabel(axisUnit)
            .chartOverlay { proxy in
                TrainingChartTap(proxy: proxy) { index in
                    if buckets.indices.contains(index) { onSelect(buckets[index].interval) }
                }
            }
            .frame(height: 156)
            .accessibilityLabel("\(metric.rawValue) by \(daily ? "day" : "week")")
            .accessibilityIdentifier("activity-chart")
            Text("Tap a bar to see its total and workouts.")
                .font(.caption).foregroundStyle(Theme.secondaryText)

            DisclosureGroup("Activity totals") { totals }
        } else {
            totals
        }
    }

    private var totals: some View {
        ForEach(buckets) { bucket in
            Button {
                onSelect(bucket.interval)
            } label: {
                LabeledContent(TrainingChartText.dates(bucket.interval, calendar: calendar),
                               value: TrainingChartText.activity(metric, bucket: bucket, weightUnit: weightUnit))
            }
            .accessibilityHint("Shows the workouts in this period")
        }
    }

    private var axisUnit: String {
        switch metric {
        case .workouts: return "workouts"
        case .sets: return "sets"
        case .volume: return "\(weightUnit) × reps"
        case .cardio: return "min"
        }
    }

    private var emptyMessage: String {
        switch metric {
        case .workouts: return "No workouts logged for this period."
        case .sets: return "No working sets logged for this period."
        case .volume: return "No lifting volume recorded for this period."
        case .cardio: return "No cardio time recorded for this period."
        }
    }

    private func chartValue(_ value: Double) -> Double {
        metric == .cardio ? value / 60 : value
    }
}

struct ActivitySelection: Hashable {
    let interval: DateInterval
    let metric: WeeklyTrainingSummary.Metric
}

struct ActivityDetailView: View {
    @Environment(\.calendar) private var calendar
    @AppStorage("weightUnit") private var weightUnit = "kg"
    @Query private var sessions: [WorkoutSession]
    let selection: ActivitySelection
    let onOpenWorkout: (WorkoutSession) -> Void

    init(selection: ActivitySelection, onOpenWorkout: @escaping (WorkoutSession) -> Void) {
        self.selection = selection
        self.onOpenWorkout = onOpenWorkout
        let start = selection.interval.start
        let end = selection.interval.end
        _sessions = Query(filter: #Predicate<WorkoutSession> {
            $0.startedAt >= start && $0.startedAt < end && $0.completedAt != nil
        })
    }

    var body: some View {
        let summary = WeeklyTrainingSummary(sessions: sessions, interval: selection.interval, calendar: calendar)
        List {
            Section {
                LabeledContent(selection.metric.rawValue,
                               value: TrainingChartText.activity(selection.metric, bucket: summary.total, weightUnit: weightUnit))
            } header: {
                Text(TrainingChartText.dates(selection.interval, calendar: calendar))
            }
            .listRowBackground(Theme.card)
            Section("Workouts") {
                if summary.total.sessions.isEmpty {
                    Text("No completed workouts").foregroundStyle(Theme.secondaryText)
                }
                ForEach(summary.total.sessions) { session in
                    WorkoutEntryButton(session: session, action: onOpenWorkout)
                }
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Activity details")
    }
}

private struct MuscleBreakdown: View {
    let current: [WeeklyTrainingSummary.MuscleTotal]
    let previous: [WeeklyTrainingSummary.MuscleTotal]

    var body: some View {
        if current.isEmpty, previous.isEmpty {
            Text("No working sets in either period").foregroundStyle(Theme.secondaryText)
        } else {
            let previousByMuscle = Dictionary(uniqueKeysWithValues: previous.map { ($0.muscle, $0) })
            let muscles = Set(current.map(\.muscle))
            let earlierOnly = previous.filter { !muscles.contains($0.muscle) }
                .map { WeeklyTrainingSummary.MuscleTotal(muscle: $0.muscle, exercises: []) }
            let maximum = current.first?.sets ?? 1
            ForEach(current + earlierOnly) { row in
                let earlier = previousByMuscle[row.muscle]
                DisclosureGroup {
                    LabeledContent("Previous period", value: TrainingChartText.sets(earlier?.sets ?? 0))
                        .font(.subheadline)
                    ForEach(row.exercises) { exercise in
                        LabeledContent(exercise.name, value: TrainingChartText.sets(exercise.sets))
                            .font(.subheadline)
                    }
                    if row.exercises.isEmpty, let earlier {
                        Text("Exercises in the previous period").font(.footnote).foregroundStyle(Theme.secondaryText)
                        ForEach(earlier.exercises) { exercise in
                            LabeledContent(exercise.name, value: TrainingChartText.sets(exercise.sets))
                                .font(.subheadline)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        LabeledContent(row.name, value: TrainingChartText.sets(row.sets))
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.control)
                                Capsule().fill(Theme.chartSecondary)
                                    .frame(width: geometry.size.width * Double(row.sets) / Double(maximum))
                            }
                        }
                        .frame(height: 7)
                        .accessibilityHidden(true)
                    }
                    .padding(.vertical, Theme.Spacing.xSmall)
                }
            }
        }
    }
}
