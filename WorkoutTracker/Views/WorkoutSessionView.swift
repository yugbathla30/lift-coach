import SwiftUI
import SwiftData

struct WorkoutSessionView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkoutRestTimer.self) private var restTimer
    @Bindable var session: WorkoutSession

    @State private var edit: CompletedWorkoutEdit?
    @State private var confirmDiscard = false
    @State private var nothingLogged = false
    @State private var updateError: String?
    @State private var confirmDelete = false

    init(session: WorkoutSession) {
        self.session = session
        _edit = State(initialValue: session.isCompleted ? CompletedWorkoutEdit(session: session) : nil)
    }

    private var hasCompletedSets: Bool {
        session.exerciseLogs.contains { $0.sets.contains(where: \.isCompleted) }
    }

    private var notes: Binding<String> {
        Binding {
            edit?.notes ?? session.notes
        } set: { value in
            if edit != nil { edit?.notes = value } else { session.notes = value }
        }
    }

    var body: some View {
        // After Discard/Delete the screen can redraw once before it closes; never read a deleted workout.
        if session.isDeleted || session.modelContext == nil {
            Theme.clear
        } else {
            content
        }
    }

    private var content: some View {
        NavigationStack {
            workoutList
            .navigationTitle(Calendar.current.isDateInToday(session.startedAt)
                             ? session.templateNameSnapshot
                             : "\(session.templateNameSnapshot) · \(session.startedAt.formatted(.dateTime.day().month(.abbreviated)))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if edit != nil {
                        Button("Cancel", role: .cancel) { dismiss() }
                    } else {
                        Menu {
                            Button("Minimise") { dismiss() }
                            Button("Discard workout", role: .destructive) { confirmDiscard = true }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("Workout options")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(edit == nil ? "Finish" : "Save", action: save)
                        .bold()
                }
            }
            .confirmationDialog(nothingLogged
                                    ? "No sets are ticked off yet. Discard this workout?"
                                    : "Discard this workout? Nothing will be saved.",
                                isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    do {
                        let sessionID = session.id
                        try WorkoutSessionService.discard(session, in: context)
                        restTimer.cancel(for: sessionID)
                        Haptics.destructiveAction()
                        dismiss()
                    } catch { updateError = error.localizedDescription }
                }
                Button("Keep logging", role: .cancel) { nothingLogged = false }
            }
            .confirmationDialog("Delete this workout? This can’t be undone.",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete workout", role: .destructive, action: deleteWorkout)
                Button("Keep workout", role: .cancel) {}
            }
            .alert("Couldn’t update workout", isPresented: Binding(
                get: { updateError != nil }, set: { if !$0 { updateError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(updateError ?? "")
            }
            .numberPadDoneButton()
        }
    }

    @ViewBuilder private var workoutList: some View {
        if let edit {
            List {
                if session.exerciseLogs.isEmpty {
                    Text("No exercises were logged for this workout.")
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Theme.card)
                }
                ForEach(session.orderedLogs) { log in
                    ExerciseLogSection(log: log, sets: edit[log], onAddSet: { addSet(to: log) },
                                       onDeleteSets: { deleteSets(at: $0, from: log) })
                }
                WorkoutNotesSection(notes: notes)
                Section {
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Text("Delete workout").foregroundStyle(Theme.danger)
                    }
                    .frame(maxWidth: .infinity)
                } footer: {
                    Text("Removes this workout from your history, charts and records.")
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
        } else {
            LiveWorkoutLog(session: session, notes: notes)
        }
    }

    private func save() {
        do {
            if let edit {
                try WorkoutSessionService.save(edit, to: session, in: context)
            } else {
                guard hasCompletedSets else { nothingLogged = true; confirmDiscard = true; return }
                try WorkoutSessionService.finish(session, in: context)
                restTimer.cancel(for: session.id)
                Haptics.workoutFinished()
            }
            AutoBackup.runQuietly(context: context)
            dismiss()
        } catch { updateError = error.localizedDescription }
    }

    private func deleteWorkout() {
        do {
            try WorkoutSessionService.discard(session, in: context)
            Haptics.destructiveAction()
            AutoBackup.runQuietly(context: context)
            dismiss()
        } catch { updateError = error.localizedDescription }
    }

    private func addSet(to log: ExerciseLog) {
        guard var edit else { return }
        let existing = edit[log]
        let suggested = existing.isEmpty ? WorkoutSessionService.suggestedSets(for: log) : []
        if suggested.isEmpty {
            let added = WorkoutSessionService.nextSet(after: existing.last)
            added.isCompleted = !existing.isEmpty   // adding a set to a finished workout means it was done
            edit[log] = existing + [added]
        } else {
            edit[log] = suggested
        }
        self.edit = edit
    }

    private func deleteSets(at offsets: IndexSet, from log: ExerciseLog) {
        guard var edit else { return }
        var sets = edit[log]
        sets.remove(atOffsets: offsets)
        edit[log] = sets
        self.edit = edit
        Haptics.destructiveAction()
    }
}

private struct ExerciseLogSection: View {
    let log: ExerciseLog
    let sets: [SetLog]
    let onAddSet: () -> Void
    let onDeleteSets: (IndexSet) -> Void

    var body: some View {
        let ex = log.templateExercise
        Section {
            if sets.isEmpty {
                Button("Log this exercise", action: onAddSet)
                    .accessibilityLabel("Log \(log.exerciseNameSnapshot)")
            } else {
                ForEach(sets) { set in
                    SetRow(set: set, mode: log.trackingMode)
                }
                .onDelete(perform: onDeleteSets)
                if log.trackingMode != .cardio {
                    Button(action: onAddSet) {
                        Label("Add set", systemImage: "plus")
                    }
                    .font(.subheadline)
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                HStack {
                    Text(log.exerciseNameSnapshot).font(.headline).textCase(nil)
                    if ex?.isOptional == true { Text("optional").font(.caption2) }
                }
                // Cached when the workout started, so typing in a set doesn't recompute history.
                if !log.lastSummary.isEmpty {
                    Text("Last: \(log.lastSummary)").font(.caption).textCase(nil)
                }
                if !log.coachNote.isEmpty {
                    Text(log.coachNote).font(.caption).textCase(nil)
                } else if ex?.isConfigured == false {
                    Text("Not configured – skipped unless you log it.").font(.caption).textCase(nil)
                }
            }
        }
        .listRowBackground(Theme.card)
    }
}

private struct SetRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Bindable var set: SetLog
    let mode: TrackingMode

    private var stacked: Bool { textSize >= .xxLarge }

    var body: some View {
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.small))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.xSmall))
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            inputs(layout)
            if set.setType != .working && !set.isWarmup {
                Text(set.setType.displayName).font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func inputs(_ layout: AnyLayout) -> some View {
        layout {
            setType
            switch mode {
            case .weightReps, .bodyweightReps:
                let unit = WeightFormat.unit
                SetField(title: mode == .weightReps ? "Weight (\(unit))" : "Added weight (\(unit))",
                         placeholder: mode == .weightReps ? unit : "+\(unit)", value: $set.weight,
                         stacked: stacked, decimal: true)
                    .font(Theme.Typography.metric)
                if !stacked {
                    Text("×").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                }
                SetField(title: "Reps", placeholder: "reps", value: $set.reps, stacked: stacked)
                    .font(Theme.Typography.metric)
                SetField(title: "Reps in reserve", placeholder: "RIR", value: $set.rir, stacked: stacked)
                    .frame(maxWidth: stacked ? nil : 50)
            case .duration:
                SetField(title: "Hold (seconds)", placeholder: "sec", value: $set.durationSeconds, stacked: stacked)
                SetField(title: "Reps", placeholder: "reps", value: $set.reps, stacked: stacked)
                    .frame(maxWidth: stacked ? nil : 60)
            case .cardio:
                SetField(title: "Duration (minutes)", placeholder: "min", value: Binding(
                    get: { set.durationSeconds.map { $0 / 60 } },
                    set: { set.durationSeconds = $0.flatMap { minutes in
                        let (seconds, overflow) = minutes.multipliedReportingOverflow(by: 60)
                        return overflow ? nil : seconds
                    } }), stacked: stacked)
                SetField(title: "Distance (km)", placeholder: "km", value: $set.distance, stacked: stacked, decimal: true)
                SetField(title: "Level", placeholder: "lvl", value: $set.level, stacked: stacked, decimal: true)
                SetField(title: "Calories (kcal)", placeholder: "kcal", value: $set.calories, stacked: stacked)
            }
            completionButton
        }
    }

    @ViewBuilder private var setType: some View {
        if mode == .cardio {
            Text("\(set.number)").font(Theme.Typography.digits(.caption)).foregroundStyle(Theme.secondaryText)
        } else {
            Menu {
                SetTypePicker(selection: $set.setType).pickerStyle(.inline)
            } label: {
                Text(set.isWarmup ? "W" : "\(set.number)")
                    .font(Theme.Typography.digits(.caption.weight(.semibold)))
                    .foregroundStyle(set.isWarmup ? Theme.warning : Theme.secondaryText)
                    .padding(.horizontal, Theme.Spacing.xSmall)
                    .frame(minWidth: 26, minHeight: 32)
                    .background(Theme.control, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                    .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Set \(set.number) type")
            .accessibilityValue(set.setType.displayName)
        }
    }

    private var completionButton: some View {
        Button {
            set.isCompleted.toggle()
            if set.isCompleted { Haptics.setCompleted() }
        } label: {
            Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(set.isCompleted ? Theme.success : Theme.secondaryText)
                .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(set.isCompleted ? "Mark set \(set.number) incomplete" : "Complete set \(set.number)")
    }
}

private struct SetField<Value: Numeric & LosslessStringConvertible>: View {
    let title: String
    let placeholder: String
    @Binding var value: Value?
    let stacked: Bool
    var decimal = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
            if stacked {
                Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            NumberField(placeholder: placeholder, value: $value, decimal: decimal)
                .multilineTextAlignment(stacked ? .leading : .center)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(title)
        }
    }
}
