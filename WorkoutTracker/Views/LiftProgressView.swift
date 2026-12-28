import Charts
import SwiftData
import SwiftUI

struct TrainingProgressView: View {
    @Binding var requestedReportDate: Date?
    @State private var path = NavigationPath()
    @State private var presentedWorkout: WorkoutSession?

    var body: some View {
        NavigationStack(path: $path) {
            LiftCatalogView(onOpenWorkout: { presentedWorkout = $0 }, onOpenReport: { path.append(Date.now) })
                .navigationDestination(for: Date.self) { WeeklyReportView(initialDate: $0).id($0) }
        }
        .fullScreenCover(item: $presentedWorkout) { WorkoutSessionView(session: $0) }
        .onChange(of: requestedReportDate, initial: true) { _, date in
            guard let date else { return }
            path = NavigationPath([date])
            requestedReportDate = nil
        }
    }
}

struct LiftCatalogView: View {
    @Query(sort: \WorkoutProgram.createdAt) private var programs: [WorkoutProgram]
    @State private var search = ""
    let onOpenWorkout: (WorkoutSession) -> Void
    let onOpenReport: () -> Void

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = programs.flatMap { program in
            program.orderedTemplates.compactMap { template -> (WorkoutTemplate, [TemplateExercise])? in
                let matches = template.orderedExercises.filter {
                    query.isEmpty || $0.name.localizedStandardContains(query)
                }
                return matches.isEmpty ? nil : (template, matches)
            }
        }
        let starred = matches.flatMap(\.1).filter { $0.isStarredForProgress == true && $0.trackingMode.usesLoad }

        List {
            Section {
                Button(action: onOpenReport) {
                    Label("Weekly report", systemImage: "chart.bar.doc.horizontal")
                }
                NavigationLink {
                    MuscleVolumeTrendView()
                } label: {
                    Label("Weekly muscle volume", systemImage: "chart.bar.xaxis")
                }
                NavigationLink {
                    BodyweightLogView()
                } label: {
                    Label("Bodyweight", systemImage: "scalemass")
                }
            }
            .listRowBackground(Theme.card)

            FirstRunHint(key: "progress", title: "Following a lift",
                         message: "Open a lift and tap its star to pin it here. Add bodyweight readings to chart relative strength.")

            if !starred.isEmpty {
                Section("Starred lifts") {
                    ForEach(starred) { exercise in
                        NavigationLink(value: exercise) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                                Label(exercise.name, systemImage: "star.fill")
                                if let template = exercise.template {
                                    Text(template.name).font(.caption).foregroundStyle(Theme.secondaryText)
                                }
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }

            if matches.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No exercises", systemImage: "dumbbell")
                        .listRowBackground(Theme.card)
                } else {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Theme.card)
                }
            }
            ForEach(matches, id: \.0.id) { template, exercises in
                let unstarred = exercises.filter { $0.isStarredForProgress != true || !$0.trackingMode.usesLoad }
                if !unstarred.isEmpty {
                    Section {
                        ForEach(unstarred) { exercise in
                            NavigationLink(exercise.name, value: exercise)
                        }
                    } header: {
                        Text(programs.count > 1 ? "\(template.name) · \(template.program?.name ?? "")" : template.name)
                    }
                    .listRowBackground(Theme.card)
                }
            }
        }
        .themedList()
        .navigationTitle("Progress")
        .searchable(text: $search, prompt: "Search exercises")
        .navigationDestination(for: TemplateExercise.self) {
            LiftProgressView(exercise: $0, onOpenWorkout: onOpenWorkout)
        }
    }
}

struct LiftProgressView: View {
    @AppStorage("weightUnit") private var weightUnit = "kg"
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.modelContext) private var context
    @State private var chosenMode: TrackingMode?
    @State private var chosenMetric: LiftProgress.Metric?
    @State private var chosenWeight: Double?
    @State private var selectedPoint: UUID?
    @State private var updateError: String?

    let exercise: TemplateExercise
    let onOpenWorkout: (WorkoutSession) -> Void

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
        let progress = LiftProgress(exercise: exercise)
        let mode = chosenMode.flatMap { progress.modes.contains($0) ? $0 : nil } ?? exercise.trackingMode
        let options = LiftProgress.Metric.options(for: mode)
        let metric = chosenMetric.flatMap { options.contains($0) ? $0 : nil } ?? options[0]
        let weights = metric == .repsAtWeight ? progress.recordedWeights : []
        let weight = chosenWeight.flatMap { weights.contains($0) ? $0 : nil } ?? weights.first
        let points = progress.points(for: metric, mode: mode, weight: weight)
        let variation = exercise.libraryEntry.flatMap {
            ExerciseSubstitution.candidates(for: $0, primaryMuscle: exercise.primaryMuscle).first
        }
        let plateau = PlateauDetector.detect(in: exercise.liftPerformances(before: .now),
                                             repRange: exercise.prescription.repRange, variation: variation?.name)

        List {
            if plateau != nil || exercise.microDeloadRequestedAt != nil {
                plateauSection(plateau)
            }
            if progress.modes.count > 1 || options.count > 1 {
                Section {
                    if progress.modes.count > 1 {
                        Picker("Tracking mode", selection: Binding(
                            get: { mode }, set: { chosenMode = $0; chosenMetric = nil }
                        )) {
                            ForEach(progress.modes) { Text($0.displayName).tag($0) }
                        }
                    }
                    if options.count > 1 {
                        Picker("Measure", selection: Binding(get: { metric }, set: { chosenMetric = $0 })) {
                            ForEach(options) { Text($0.rawValue).tag($0) }
                        }
                    }
                    if metric == .repsAtWeight {
                        if weights.isEmpty {
                            Text("No recorded weights").foregroundStyle(Theme.secondaryText)
                        } else {
                            Picker("Recorded weight", selection: Binding(get: { weight }, set: { chosenWeight = $0 })) {
                                ForEach(weights, id: \.self) {
                                    Text(TrainingChartText.value($0, unit: weightUnit))
                                        .font(Theme.Typography.digits(.body))
                                        .tag(Optional($0))
                                }
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }

            Section(metric.rawValue) {
                let hasMeasurements = points.contains { $0.value != nil }
                if points.isEmpty {
                    Text("No completed workouts for this measure").foregroundStyle(Theme.secondaryText)
                } else {
                    if !hasMeasurements {
                        Text("No values logged for \(metric.rawValue.lowercased()).")
                            .foregroundStyle(Theme.secondaryText)
                    } else if let latest = points.last {
                        LabeledContent("Latest workout") {
                            Text(summary(latest, metric: metric))
                                .font(Theme.Typography.digits(.body))
                        }
                    }
                    if !textSize.isAccessibilitySize, hasMeasurements {
                        progressChart(points, metric: metric)
                        Text("Tap a point to see its sets and workout.")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    if textSize.isAccessibilitySize {
                        pointRows(points, metric: metric)
                    } else {
                        DisclosureGroup("Workout measurements") { pointRows(points, metric: metric) }
                    }
                }
            }
            .listRowBackground(Theme.card)

            if metric == .estimatedMax {
                Section {
                    Text(mode == .bodyweightReps
                         ? "Epley estimate using added load on sets of 1–12 reps."
                         : "Epley estimate from loaded sets of 1–12 reps.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                .listRowBackground(Theme.card)
            }
            if mode.usesLoad {
                repRecordsSection(progress.repRecords(for: mode), mode: mode)
            }
            if exercise.isStarredForProgress == true && mode == exercise.trackingMode && mode.usesLoad {
                RelativeStrengthSection(progress: progress, usesAddedLoad: mode == .bodyweightReps)
            }
        }
        .themedList()
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if exercise.trackingMode.usesLoad {
                ToolbarItem(placement: .topBarTrailing) {
                    let starred = exercise.isStarredForProgress == true
                    Button(action: toggleStar) {
                        Image(systemName: starred ? "star.fill" : "star")
                            .foregroundStyle(starred ? Theme.record : Theme.accent)
                    }
                    .accessibilityLabel(starred ? "Unstar lift" : "Star lift")
                    .accessibilityIdentifier("star-lift")
                }
            }
        }
        .navigationDestination(item: $selectedPoint) { id in
            ProgressPointView(exercise: exercise, pointID: id, mode: mode, metric: metric,
                              weight: weight, onOpenWorkout: onOpenWorkout)
        }
        .alert("Couldn’t update lift", isPresented: Binding(
            get: { updateError != nil }, set: { if !$0 { updateError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(updateError ?? "")
        }
    }

    private func repRecordsSection(_ loads: [Int: Double], mode: TrackingMode) -> some View {
        Section("Rep records") {
            if loads.isEmpty {
                Text("Log a working set with load and 1–15 reps to see your rep bests.")
                    .foregroundStyle(Theme.secondaryText)
            } else {
                DisclosureGroup(mode == .bodyweightReps ? "Best added load at 1–15 reps" : "Best load at 1–15 reps") {
                    ForEach(PersonalRecords.repCounts, id: \.self) { reps in
                        LabeledContent(reps == 1 ? "1 rep" : "\(reps) reps") {
                            Text(WorkoutSetText.load(loads[reps], unit: weightUnit))
                                .font(Theme.Typography.digits(.body))
                                .accessibilityLabel(loads[reps].map { WorkoutSetText.load($0, unit: weightUnit) }
                                                    ?? "No record")
                        }
                    }
                }
            }
        }
        .listRowBackground(Theme.card)
    }

    private func toggleStar() {
        do {
            if context.hasChanges { try context.save() }
            exercise.isStarredForProgress = exercise.isStarredForProgress == true ? nil : true
            do {
                try context.save()
            } catch {
                context.rollback()
                throw error
            }
            AutoBackup.runQuietly(context: context)
        } catch {
            updateError = error.localizedDescription
        }
    }

    private func plateauSection(_ plateau: PlateauDetector.Plateau?) -> some View {
        Section(plateau == nil ? "Micro-deload" : "Plateau") {
            if let plateau {
                let range = plateau.suggestedRepRange
                Text("Your best estimated 1RM hasn’t improved over three workouts.")
                Text("Try \(range.lowerBound)–\(range.upperBound) reps.")
                if let variation = plateau.variation {
                    Text("Try \(variation).")
                } else {
                    Text("Try a different variation of this lift.")
                }
            }
            if exercise.microDeloadRequestedAt != nil {
                Text("Micro-deload queued for your next regular workout with this lift.")
                    .foregroundStyle(Theme.secondaryText)
                Button("Cancel micro-deload") { setMicroDeloadQueued(false) }
            } else if let plateau {
                let reduction = plateau.microDeloadReduction.formatted(.percent)
                Button("Queue micro-deload (\(reduction) lighter)") { setMicroDeloadQueued(true) }
            }
        }
        .listRowBackground(Theme.card)
    }

    private func setMicroDeloadQueued(_ queued: Bool) {
        do {
            try DeloadService.setMicroDeloadQueued(queued, for: exercise, at: .now, in: context)
            AutoBackup.runQuietly(context: context)
        } catch {
            updateError = error.localizedDescription
        }
    }

    private func progressChart(_ points: [LiftProgress.Point], metric: LiftProgress.Metric) -> some View {
        Chart {
            ForEach(points.indices, id: \.self) { index in
                let point = points[index]
                if let value = point.value {
                    if metric == .estimatedMax {
                        LineMark(x: .value("Workout date", String(index)), y: .value(metric.rawValue, value),
                                 series: .value("Movement", point.movement ?? ""))
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                    }
                    PointMark(x: .value("Workout date", String(index)), y: .value(metric.rawValue, value))
                        .foregroundStyle(point.isRecord ? Theme.record : Theme.accent)
                        .symbol(point.isRecord ? .diamond : .circle)
                        .symbolSize(45)
                        .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .shortened))
                        .accessibilityValue(summary(point, metric: metric))
                }
            }
        }
        .chartXScale(domain: points.indices.map(String.init))
        .chartXAxis {
            let step = max(1, (points.count + 3) / 4)
            AxisMarks(values: points.indices.filter { $0.isMultiple(of: step) }.map(String.init)) { tick in
                AxisGridLine()
                AxisValueLabel {
                    if let key = tick.as(String.self), let index = Int(key), points.indices.contains(index) {
                        Text(points[index].date.formatted(.dateTime.month(.abbreviated).day()))
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .chartYAxisLabel(metric.unit(weightUnit: weightUnit))
        .chartOverlay { proxy in
            TrainingChartTap(proxy: proxy) { index in
                if points.indices.contains(index) { selectedPoint = points[index].id }
            }
        }
        .frame(height: 180)
        .accessibilityLabel("\(metric.rawValue) by workout")
        .accessibilityIdentifier("lift-progress-chart")
    }

    private func pointRows(_ points: [LiftProgress.Point], metric: LiftProgress.Metric) -> some View {
        ForEach(points.reversed()) { point in
            Button {
                selectedPoint = point.id
            } label: {
                LabeledContent(point.date.formatted(date: .abbreviated, time: .shortened),
                               value: summary(point, metric: metric))
            }
            .accessibilityHint("Shows the sets in this workout")
        }
    }

    private func summary(_ point: LiftProgress.Point, metric: LiftProgress.Metric) -> String {
        let value = metric.formatted(point.value, weightUnit: weightUnit)
        let record = point.isRecord ? "\(value) · Personal record" : value
        return point.exerciseName == exercise.name ? record : "\(point.exerciseName) · \(record)"
    }
}

private struct ProgressPointView: View {
    @AppStorage("weightUnit") private var weightUnit = "kg"
    let exercise: TemplateExercise
    let pointID: UUID
    let mode: TrackingMode
    let metric: LiftProgress.Metric
    let weight: Double?
    let onOpenWorkout: (WorkoutSession) -> Void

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
        List {
            if let point = LiftProgress(exercise: exercise).points(for: metric, mode: mode, weight: weight)
                .first(where: { $0.id == pointID }) {
                Section {
                    if point.exerciseName != exercise.name {
                        LabeledContent("Exercise", value: point.exerciseName)
                    }
                    LabeledContent(metric.rawValue, value: metric.formatted(point.value, weightUnit: weightUnit))
                    if let weight, metric == .repsAtWeight {
                        LabeledContent("Recorded weight", value: TrainingChartText.value(weight, unit: weightUnit))
                    }
                    if point.isRecord {
                        Label("Personal record", systemImage: "trophy.fill").foregroundStyle(Theme.record)
                    }
                    WorkoutEntryButton(session: point.session, action: onOpenWorkout)
                } header: {
                    Text(point.date.formatted(date: .abbreviated, time: .shortened))
                }
                .listRowBackground(Theme.card)

                Section("Completed sets") {
                    if point.sets.isEmpty {
                        Text("No completed sets").foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(point.sets) { set in
                        ProgressSetRow(set: set, mode: mode, weightUnit: weightUnit,
                                       isRecord: set.id == point.recordSetID)
                    }
                }
                .listRowBackground(Theme.card)
            } else {
                ContentUnavailableView("Workout unavailable", systemImage: "dumbbell")
                    .listRowBackground(Theme.card)
            }
        }
        .themedList()
        .navigationTitle("Workout sets")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProgressSetRow: View {
    let set: SetLog
    let mode: TrackingMode
    let weightUnit: String
    let isRecord: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
            Text("Set \(set.number)" + (set.setType == .working ? "" : " · \(set.setType.displayName)"))
                .font(.subheadline.weight(.semibold))
            if isRecord {
                Label("Personal record", systemImage: "trophy.fill")
                    .font(.caption).foregroundStyle(Theme.record)
            }
            Group {
                switch mode {
                case .weightReps, .bodyweightReps:
                    if mode == .weightReps || set.recordedWeight != nil {
                        LabeledContent("Load", value: TrainingChartText.value(set.recordedWeight, unit: weightUnit))
                    }
                    LabeledContent("Reps", value: set.recordedReps.map { String($0) } ?? "No measurement")
                    if let rir = set.rir { LabeledContent("Reps in reserve", value: "\(rir)") }
                case .duration, .cardio:
                    LabeledContent("Duration", value: set.recordedDuration.map { TrainingChartText.duration(Double($0)) }
                                   ?? "No measurement")
                    if mode == .cardio {
                        LabeledContent("Distance", value: TrainingChartText.value(set.recordedDistance, unit: "km"))
                        if let level = set.level { LabeledContent("Level", value: TrainingChartText.number(level)) }
                        if let calories = set.calories { LabeledContent("Calories", value: "\(calories) kcal") }
                    } else if let reps = set.recordedReps {
                        LabeledContent("Reps", value: "\(reps)")
                    }
                }
            }
            .font(Theme.Typography.digits(.subheadline))
        }
    }
}

private extension LiftProgress.Metric {
    func unit(weightUnit: String) -> String {
        switch self {
        case .topLoad, .estimatedMax: return weightUnit
        case .repsAtWeight, .bestReps: return "reps"
        case .longestHold, .cardioTime: return "s"
        case .distance: return "km"
        }
    }

    func formatted(_ value: Double?, weightUnit: String) -> String {
        guard let value else { return "No measurement" }
        switch self {
        case .longestHold, .cardioTime:
            return TrainingChartText.duration(value)
        case .estimatedMax:
            return "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(weightUnit)"
        default:
            return TrainingChartText.value(value, unit: unit(weightUnit: weightUnit))
        }
    }
}
