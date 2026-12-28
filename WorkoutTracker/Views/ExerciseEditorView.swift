import SwiftUI
import SwiftData

struct ExerciseEditorView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Bindable var exercise: TemplateExercise
    @AppStorage("weightUnit") private var unit = "kg"
    @State private var showingLibrary = false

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
        Form {
            Section("Exercise") {
                TextField("Name", text: $exercise.name)
                Picker("Tracking", selection: Binding(get: { exercise.trackingMode },
                                                      set: { exercise.trackingMode = $0 })) {
                    ForEach(TrackingMode.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Optional", isOn: $exercise.isOptional)
                Button { showingLibrary = true } label: {
                    if let entry = exercise.libraryEntry {
                        LabeledContent("Library link", value: entry.name)
                    } else {
                        Label("Link to library", systemImage: "link")
                    }
                }
            }
            .listRowBackground(Theme.card)

            if exercise.hasSuggestion, exercise.trackingMode.usesReps {
                suggestionSection
            }

            prescriptionSection

            Section("Muscles") {
                Picker("Primary", selection: Binding(get: { exercise.primaryMuscle },
                                                     set: { exercise.primaryMuscle = $0 })) {
                    Text("None").tag(MuscleGroup?.none)
                    ForEach(MuscleGroup.allCases) { Text($0.displayName).tag(Optional($0)) }
                }
                NavigationLink {
                    SecondaryMusclePicker(selection: Binding(get: { exercise.secondaryMuscles },
                                                             set: { exercise.secondaryMuscles = $0 }),
                                          excluding: exercise.primaryMuscle)
                } label: {
                    LabeledContent("Secondary",
                                   value: exercise.secondaryMuscles.isEmpty ? "None"
                                        : exercise.secondaryMuscles.map(\.displayName).joined(separator: ", "))
                }
                Toggle("Stretch-biased", isOn: $exercise.isStretchBiased)
            }
            .listRowBackground(Theme.card)

            if let template = exercise.template { SplitVolumePreview(template: template) }

            if let entry = exercise.libraryEntry {
                Section {
                    DisclosureGroup("Form cues") {
                        ForEach(entry.cues, id: \.self) { Text($0) }
                    }
                }
                .listRowBackground(Theme.card)
            }

            Section("Notes") {
                TextField("Machine setup (e.g. seat 4, pin 3)", text: Binding(
                    get: { exercise.setupNote ?? "" }, set: { exercise.setupNote = $0.isEmpty ? nil : $0 }
                ), axis: .vertical)
                    .lineLimit(1...3)
                TextField("Cues, grip…", text: $exercise.notes, axis: .vertical)
                    .lineLimit(2...6)
            }
            .listRowBackground(Theme.card)

            ExerciseProgressSection(exercise: exercise)
        }
        .themedList()
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .numberPadDoneButton()
        .sheet(isPresented: $showingLibrary) { ExerciseLibraryPicker(purpose: .link(exercise)) }
    }

    // MARK: Sections

    private var suggestionSection: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.medium))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.medium))
        return Section {
            layout {
                VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                    Text("Suggested starting point").font(.subheadline.bold())
                    Text("\(exercise.suggestedSets ?? 0) sets × \(exercise.suggestedMinReps ?? 0)–\(exercise.suggestedMaxReps ?? 0) reps")
                        .font(Theme.Typography.digits(.subheadline)).foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Use") {
                    withAnimation(reduceMotion ? nil : .default) { exercise.acceptSuggestion() }
                }
                .buttonStyle(.secondaryAction)
            }
        } footer: {
            Text("Only a suggestion – weights are never filled in for you.")
        }
        .listRowBackground(Theme.card)
    }

    @ViewBuilder private var prescriptionSection: some View {
        Section {
            switch exercise.trackingMode {
            case .weightReps, .bodyweightReps:
                IntField("Sets", value: $exercise.prescribedSets)
                IntField("Min reps", value: $exercise.minReps)
                IntField("Max reps", value: $exercise.maxReps)
                Picker("Movement", selection: $exercise.isCompoundOverride) {
                    Text("Automatic (\(exercise.defaultsToCompound ? "Compound" : "Isolation"))")
                        .tag(Bool?.none)
                    Text("Compound").tag(Optional(true))
                    Text("Isolation").tag(Optional(false))
                }
                targetRIRPickers
                if exercise.trackingMode == .weightReps {
                    Picker("Load rounding", selection: $exercise.usesBarbellOverride) {
                        Text("Automatic (\(exercise.defaultsToBarbell ? "Barbell plates" : "Weight increment"))")
                            .tag(Bool?.none)
                        Text("Barbell plates").tag(Optional(true))
                        Text("Weight increment").tag(Optional(false))
                    }
                }
                DoubleField(exercise.trackingMode == .weightReps ? "Starting weight (\(unit))"
                                                                  : "Added weight (\(unit), optional)",
                            value: $exercise.startingWeight)
                DoubleField("Weight increment (\(unit))", value: $exercise.weightIncrement)
                restPicker
            case .duration:
                IntField("Sets", value: $exercise.prescribedSets)
                IntField("Target hold (seconds)", value: $exercise.targetDurationSeconds)
                IntField("Increase by (seconds)", value: $exercise.durationIncrementSeconds)
                restPicker
            case .cardio:
                IntField("Target duration (minutes)", value: Binding(
                    get: { exercise.targetDurationSeconds.map { $0 / 60 } },
                    set: { exercise.targetDurationSeconds = $0.map { $0 * 60 } }))
                IntField("Increase by (minutes)", value: Binding(
                    get: { exercise.durationIncrementSeconds.map { $0 / 60 } },
                    set: { exercise.durationIncrementSeconds = $0.map { $0 * 60 } }))
                DoubleField("Target distance (km, optional)", value: $exercise.targetDistance)
            }
        } header: {
            Text("Prescription")
        } footer: {
            if exercise.trackingMode.usesReps, let lo = exercise.minReps, let hi = exercise.maxReps, hi < lo {
                Text("Max reps must be at least min reps.").foregroundStyle(Theme.danger)
            } else if !exercise.isConfigured {
                Text(missingHint).foregroundStyle(Theme.warning)
            } else if let inc = exercise.weightIncrement, let w = exercise.startingWeight, w > 0, inc > w * 0.25 {
                Text("A \(WeightFormat.string(inc)) increment is \(Int((inc / w * 100).rounded()))% of your starting weight – most lifters use 1–2.5 \(unit) for small lifts.")
                    .foregroundStyle(Theme.warning)
            }
        }
        .listRowBackground(Theme.card)
    }

    private var targetRIRPickers: some View {
        let range = exercise.targetRIRRange
        let limits = Prescription.selectableRIR
        return Group {
            Picker("Min target RIR", selection: Binding(get: { exercise.targetRIRRange.lowerBound }, set: {
                exercise.minRIR = $0
                exercise.maxRIR = range.upperBound
            })) {
                ForEach(limits.lowerBound...range.upperBound, id: \.self) { Text($0.formatted()).tag($0) }
            }
            Picker("Max target RIR", selection: Binding(get: { exercise.targetRIRRange.upperBound }, set: {
                exercise.maxRIR = $0
                exercise.minRIR = range.lowerBound
            })) {
                ForEach(range.lowerBound...limits.upperBound, id: \.self) { Text($0.formatted()).tag($0) }
            }
            if exercise.minRIR != nil || exercise.maxRIR != nil {
                Button("Use default RIR range") {
                    exercise.minRIR = nil
                    exercise.maxRIR = nil
                }
            }
        }
    }

    private var restPicker: some View {
        let kind = RestExerciseKind.infer(name: exercise.name, mode: exercise.trackingMode,
                                         compoundOverride: exercise.isCompoundOverride ?? exercise.libraryEntry?.pattern.isCompound)
        return RestPicker(seconds: $exercise.restSeconds, defaultSeconds: kind.defaultSeconds)
    }

    private var missingHint: String {
        switch exercise.trackingMode {
        case .weightReps:     return "Enter sets, a rep range and your starting weight to start logging."
        case .bodyweightReps: return "Enter sets and a rep range to start logging."
        case .duration:       return "Enter sets and a target hold time to start logging."
        case .cardio:         return "Enter a target duration to start logging."
        }
    }
}

// MARK: - Progress (history + next recommendation)

struct ExerciseProgressSection: View {
    let exercise: TemplateExercise

    var body: some View {
        let progress = exercise.progress
        Section("Progress") {
            VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                Text("Next time").font(.caption).foregroundStyle(Theme.secondaryText)
                Text(RecommendationText.headline(progress.recommendation, mode: exercise.trackingMode))
                    .font(Theme.Typography.digits(.headline))
                Text(progress.recommendation.message).font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            if let prev = progress.previous {
                LabeledContent("Last session", value: prev.setsDescription)
                if let name = prev.exerciseName, name != exercise.name { LabeledContent("Exercise", value: name) }
                LabeledContent("Date", value: prev.date.formatted(date: .abbreviated, time: .omitted))
                if let rir = prev.averageRIR {
                    LabeledContent("Avg RIR", value: rir.formatted(.number.precision(.fractionLength(1))))
                }
            }
            if !progress.sessions.isEmpty {
                LabeledContent("Sessions logged", value: "\(progress.sessions.count)")
                LabeledContent("Completed sets", value: "\(progress.totalCompletedSets)")
                if exercise.trackingMode.usesLoad, progress.totalVolume > 0 {
                    LabeledContent("Total volume", value: WeightFormat.string(progress.totalVolume))
                }
                if let best = progress.bestEstimated1RM {
                    LabeledContent("Best est. 1RM", value: WeightFormat.string(ExerciseHistoryRounding.one(best)))
                }
                NavigationLink("Full history") { ExerciseHistoryView(exercise: exercise) }
            }
        }
        .listRowBackground(Theme.card)
    }
}

enum ExerciseHistoryRounding {
    static func one(_ x: Double) -> Double { (x * 10).rounded() / 10 }
}

enum RecommendationText {
    static func headline(_ r: Recommendation, mode: TrackingMode) -> String {
        if r.kind == .needsSetup { return "Set up this exercise" }
        switch mode {
        case .weightReps:
            return "\(r.sets ?? 0) × \(r.targetReps ?? 0) @ \(WeightFormat.string(r.weight))"
        case .bodyweightReps:
            let load = (r.weight ?? 0) > 0 ? " +\(WeightFormat.string(r.weight))" : ""
            return "\(r.sets ?? 0) × \(r.targetReps ?? 0)\(load)"
        case .duration:
            return "\(r.sets ?? 0) × \(DurationFormat.string(r.durationSeconds))"
        case .cardio:
            var s = DurationFormat.string(r.durationSeconds)
            if let d = r.distance { s += " · \(d.formatted()) km" }
            return s
        }
    }
}

// MARK: - Small inputs

struct IntField: View {
    let title: String
    @Binding var value: Int?
    init(_ title: String, value: Binding<Int?>) { self.title = title; self._value = value }

    var body: some View {
        LabeledNumberInput(title: title, value: $value)
    }
}

struct DoubleField: View {
    let title: String
    @Binding var value: Double?
    init(_ title: String, value: Binding<Double?>) { self.title = title; self._value = value }

    var body: some View {
        LabeledNumberInput(title: title, value: $value, decimal: true)
    }
}

private struct LabeledNumberInput<Value: Numeric & LosslessStringConvertible>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var fieldWidth: CGFloat = 100
    let title: String
    @Binding var value: Value?
    var decimal = false

    var body: some View {
        if textSize >= .xxLarge {
            VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                Text(title).accessibilityHidden(true)
                field.textFieldStyle(.roundedBorder)
            }
        } else {
            LabeledContent(title) {
                field.multilineTextAlignment(.trailing)
                    .frame(maxWidth: fieldWidth)
            }
        }
    }

    private var field: some View {
        NumberField(placeholder: "—", value: $value, decimal: decimal)
            .accessibilityLabel(title)
    }
}

struct RestPicker: View {
    @Binding var seconds: Int?
    let defaultSeconds: Int

    private var options: [Int] {
        let presets = [30, 45, 60, 75, 90, 120, 150, 180, 240, 300]
        guard let seconds, !presets.contains(seconds) else { return presets }
        return (presets + [seconds]).sorted()
    }

    var body: some View {
        Picker("Rest", selection: $seconds) {
            Text("Automatic (\(DurationFormat.string(defaultSeconds)))").tag(Int?.none)
            ForEach(options, id: \.self) { option in
                Text(option > 0 ? DurationFormat.string(option) : "Off").tag(Optional(option))
            }
        }
    }
}

struct SecondaryMusclePicker: View {
    @Binding var selection: [MuscleGroup]
    let excluding: MuscleGroup?

    var body: some View {
        List(MuscleGroup.allCases.filter { $0 != excluding }) { m in
            let selected = selection.contains(m)
            Button {
                if selected { selection.removeAll { $0 == m } } else { selection.append(m) }
            } label: {
                HStack {
                    Text(m.displayName).foregroundStyle(Theme.text)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark").foregroundStyle(Theme.accent).accessibilityHidden(true)
                    }
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Secondary Muscles")
    }
}
