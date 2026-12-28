import SwiftUI

struct CurrentSetCard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Bindable var set: SetLog
    @Bindable var log: ExerciseLog
    let position: String
    let previous: SetLog?
    let suggestion: SetCoach.Suggestion?
    let unit: String
    let onEdit: () -> Void
    let onPlates: () -> Void
    let onSwap: (() -> Void)?
    let onAddWarmups: (() -> Void)?
    let onComplete: () -> Void

    private var mode: TrackingMode { log.trackingMode }

    private var increment: Double? {
        log.weightIncrement.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    private var target: PendingSetTarget { PendingSetTarget(set: set, suggestion: suggestion) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.large) {
            exerciseHeading
            setupNoteField
            setHeading

            if mode.usesReps {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Spacing.xSmall) {
                        loadControls
                        Text("×").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                        repControls
                    }
                    VStack(spacing: Theme.Spacing.medium) {
                        loadControls
                        repControls
                    }
                }
                rirControls
                if let advice = target.activeSuggestion {
                    Text(advice.reason).font(.subheadline).foregroundStyle(Theme.accent)
                }
            } else {
                SetValueFields(set: set, mode: mode, unit: unit)
            }

            Button {
                guard set.isPending else { return }
                target.acceptSuggestion()
                onComplete()
            } label: {
                Label(mode == .cardio ? "Log cardio" : "Log set", systemImage: "checkmark")
                    .frame(maxWidth: .infinity, minHeight: 38)
            }
            .buttonStyle(.primaryAction)

            if let previous {
                Label("Last time · \(WorkoutSetText.summary(for: previous, mode: mode, unit: unit))",
                      systemImage: "clock.arrow.circlepath")
                    .font(Theme.Typography.digits(.subheadline))
                    .foregroundStyle(Theme.secondaryText)
            }
            if !log.coachNote.isEmpty && !set.isWarmup {
                Text(log.coachNote).font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            if let entry = log.libraryEntry {
                DisclosureGroup("Form cues") {
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        ForEach(entry.cues, id: \.self) { Text($0) }
                    }
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Theme.Spacing.small)
                }
                .font(.subheadline)
            }
            if let onAddWarmups {
                Button(action: onAddWarmups) { Label("Add warm-ups", systemImage: "plus") }
                    .buttonStyle(.secondaryAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var exerciseHeading: some View {
        let layout = textSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.small))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.small))
        return layout {
            Text(log.exerciseNameSnapshot)
                .font(.title2.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let onSwap {
                Button(action: onSwap) { Label("Swap", systemImage: "arrow.left.arrow.right") }
                    .buttonStyle(.secondaryAction)
                    .accessibilityLabel("Swap \(log.exerciseNameSnapshot)")
            }
        }
    }

    private var setupNoteField: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "slider.horizontal.3")
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            TextField("Add setup note", text: $log.machineSetup, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...3)
                .frame(minHeight: Theme.tapTarget)
                .accessibilityLabel("Machine setup")
        }
        .padding(.horizontal, Theme.Spacing.small)
        .background(Theme.control, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }

    private var setHeading: some View {
        let layout = textSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xSmall))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.small))
        return layout {
            Text(position)
                .font(Theme.Typography.digits(.subheadline.weight(.semibold)))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if mode != .cardio {
                SetTypePicker(selection: $set.setType)
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(minHeight: Theme.tapTarget)
            }
        }
    }

    private var loadControls: some View {
        let title: String
        switch (mode, log.libraryEntry?.equipment) {
        case (.bodyweightReps, _): title = "Added load"
        case (_, .dumbbell): title = "Load per dumbbell"
        case (_, .kettlebell): title = "Load per kettlebell"
        default: title = "Load"
        }
        let load = target.weight ?? 0
        let value = WorkoutSetText.load(target.weight, unit: unit)
        return adjustment(title) {
            stepButton("Decrease load", icon: "minus", enabled: increment != nil && load > 0) { stepLoad(-1) }
            Text(value)
                .font(Theme.Typography.metric)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                .contentShape(Rectangle())
                .gesture(LongPressGesture().exclusively(before: TapGesture()).onEnded { gesture in
                    switch gesture {
                    case .first: onPlates()
                    case .second: onEdit()
                    }
                })
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityHint("Edits set values")
                .accessibilityAction { onEdit() }
                .accessibilityAction(named: Text("Plate calculator")) { onPlates() }
            stepButton("Increase load", icon: "plus", enabled: increment != nil) { stepLoad(1) }
        }
    }

    private var repControls: some View {
        let reps = max(0, target.reps ?? 0)
        let value = target.reps?.formatted() ?? "—"
        return adjustment("Reps") {
            stepButton("Decrease reps", icon: "minus", enabled: reps > 0) { target.reps = reps - 1 }
            Button(action: onEdit) {
                Text(value)
                    .font(Theme.Typography.metric)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reps")
            .accessibilityValue(value)
            stepButton("Increase reps", icon: "plus", enabled: reps < Int.max) { target.reps = reps + 1 }
        }
    }

    private func adjustment<Content: View>(_ title: String, @ViewBuilder controls: () -> Content) -> some View {
        VStack(spacing: Theme.Spacing.tight) {
            Text(title).font(.caption).foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
            HStack(spacing: 0, content: controls)
        }
        .frame(maxWidth: .infinity)
    }

    private func stepButton(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.control, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private func stepLoad(_ direction: Double) {
        guard let increment else { return }
        let weight = max(0, (target.weight ?? 0) + direction * increment)
        if weight.isFinite { target.weight = weight }
    }

    private var rirControls: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            Text("RIR \(WorkoutSetText.rirRange(log.targetRIRRange(for: set))) target · optional")
                .font(.caption).foregroundStyle(Theme.secondaryText)
            ViewThatFits(in: .horizontal) {
                rirRow(0...5)
                VStack(spacing: Theme.Spacing.xSmall) {
                    rirRow(0...2)
                    rirRow(3...5)
                }
            }
        }
    }

    private func rirRow(_ values: ClosedRange<Int>) -> some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                let selected = set.rir == value
                Button { set.rir = selected ? nil : value } label: {
                    Text("\(value)")
                        .font(Theme.Typography.digits(.body.weight(.semibold)))
                        .foregroundStyle(selected ? Theme.onAccent : Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(selected ? Theme.accent : Theme.control,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .padding(Theme.Spacing.tight)
                        .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(value) reps in reserve")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

struct SetTypePicker: View {
    @Binding var selection: SetType

    var body: some View {
        Picker("Set type", selection: $selection) {
            ForEach(SetType.allCases) { type in Text(type.displayName).tag(type) }
        }
    }
}

enum WorkoutSetText {
    static func load(_ weight: Double?, unit: String) -> String {
        weight.map { PlateSettings.weightText($0, unit: unit) } ?? "—"
    }

    static func rirRange(_ range: ClosedRange<Int>) -> String {
        range.lowerBound == range.upperBound ? "\(range.lowerBound)" : "\(range.lowerBound)–\(range.upperBound)"
    }

    static func target(for set: SetLog, in log: ExerciseLog, unit: String, suggestion: SetCoach.Suggestion?) -> String {
        let mode = log.trackingMode
        guard mode.usesReps else { return summary(for: set, mode: mode, unit: unit) }
        let values = PendingSetTarget(set: set, suggestion: suggestion)
        let weight = load(values.weight, unit: unit)
        let loadText: String
        if mode == .bodyweightReps {
            loadText = (values.weight ?? 0) > 0 ? "Bodyweight +\(weight)" : "Bodyweight"
        } else {
            loadText = weight
        }
        let reps = values.reps?.formatted() ?? "—"
        return "\(loadText) × \(reps) @ RIR \(rirRange(log.targetRIRRange(for: set)))"
    }

    static func summary(for set: SetLog, mode: TrackingMode, unit: String) -> String {
        switch mode {
        case .weightReps, .bodyweightReps:
            let reps = set.recordedReps.map { "\($0.formatted()) reps" } ?? "— reps"
            let strength = mode == .bodyweightReps && (set.recordedWeight ?? 0) == 0
                ? reps : "\(load(set.recordedWeight, unit: unit)) × \(reps)"
            return strength + (set.rir.map { " @ \($0) RIR" } ?? "")
        case .duration:
            let reps = set.recordedReps.map { " · \($0.formatted()) reps" } ?? ""
            return DurationFormat.string(set.recordedDuration) + reps
        case .cardio:
            let distance = set.recordedDistance.map { " · \($0.formatted()) km" } ?? ""
            return DurationFormat.string(set.recordedDuration) + distance
        }
    }
}

struct SetValueFields: View {
    @Bindable var set: SetLog
    let mode: TrackingMode
    let unit: String
    var suggestion: SetCoach.Suggestion? = nil

    var body: some View {
        switch mode {
        case .weightReps, .bodyweightReps:
            let target = PendingSetTarget(set: set, suggestion: suggestion)
            DoubleField(mode == .bodyweightReps ? "Added weight (\(unit))" : "Weight (\(unit))", value: Binding(
                get: { target.weight }, set: { target.weight = $0 }
            ))
            IntField("Reps", value: Binding(get: { target.reps }, set: { target.reps = $0 }))
            IntField("Reps in reserve", value: $set.rir)
        case .duration:
            IntField("Hold (seconds)", value: $set.durationSeconds)
            IntField("Reps", value: $set.reps)
        case .cardio:
            IntField("Duration (minutes)", value: Binding(
                get: { set.durationSeconds.map { $0 / 60 } },
                set: { minutes in
                    set.durationSeconds = minutes.flatMap { value in
                        let (seconds, overflow) = value.multipliedReportingOverflow(by: 60)
                        return overflow ? nil : seconds
                    }
                }
            ))
            DoubleField("Distance (km)", value: $set.distance)
            DoubleField("Level", value: $set.level)
            IntField("Calories (kcal)", value: $set.calories)
        }
    }
}

struct SetValueEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var set: SetLog
    let log: ExerciseLog
    let unit: String
    let suggestion: SetCoach.Suggestion?
    let onMarkIncomplete: (() -> Void)?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if log.trackingMode != .cardio { SetTypePicker(selection: $set.setType) }
                    SetValueFields(set: set, mode: log.trackingMode, unit: unit, suggestion: suggestion)
                }
                .listRowBackground(Theme.card)
                if let onMarkIncomplete {
                    Section {
                        Button("Mark incomplete") {
                            onMarkIncomplete()
                            dismiss()
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .themedList()
            .navigationTitle(log.exerciseNameSnapshot)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .numberPadDoneButton()
        }
    }
}
