import SwiftUI
import SwiftData

struct TemplateEditorView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var context
    @Bindable var template: WorkoutTemplate
    @Query(WorkoutSession.openWorkout) private var openSessions: [WorkoutSession]

    @State private var showingAdd = false
    @State private var liveSession: WorkoutSession?
    @State private var editMode: EditMode = .inactive

    var body: some View {
        // Tabs keep their screens open, so this can outlive a delete or restore made in another tab.
        if template.isDeleted || template.modelContext == nil {
            ContentUnavailableView("Workout day unavailable", systemImage: "calendar.badge.exclamationmark")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        let exercises = template.orderedExercises
        List {
            Section("Day") {
                TextField("Name", text: $template.name)
                TextField("Category (e.g. Back / Biceps)", text: $template.category)
                WeekdayPicker(selection: Binding(get: { template.weekdays },
                                                 set: { template.weekdays = $0 }))
            }
            .listRowBackground(Theme.card)

            Section {
                if exercises.isEmpty {
                    Text("Add an exercise to build this workout day.").foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                    let next = index + 1 < exercises.count ? exercises[index + 1] : nil
                    let linked = exercise.supersetGroup != nil && exercise.supersetGroup == next?.supersetGroup
                    NavigationLink {
                        ExerciseEditorView(exercise: exercise)
                    } label: {
                        ExerciseRow(exercise: exercise, linkedToNext: linked)
                    }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if let next { linkAction(after: exercise, next: next, linked: linked) }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { deleteExercises([exercise]) }
                                label: { Label("Delete", systemImage: "trash") }
                            Button { template.duplicate(exercise, context: context) }
                                label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                                .tint(Theme.duplicateAction)
                        }
                        .contextMenu {
                            if let next { linkAction(after: exercise, next: next, linked: linked) }
                            Button { template.duplicate(exercise, context: context) }
                                label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Button(role: .destructive) { deleteExercises([exercise]) }
                                label: { Label("Delete", systemImage: "trash") }
                        }
                }
                .onMove { template.moveExercises(from: $0, to: $1) }
                .onDelete { offsets in
                    let ordered = template.orderedExercises
                    deleteExercises(offsets.map { ordered[$0] })
                }

                Button { showingAdd = true } label: { Label("Add exercise", systemImage: "plus") }
            } header: {
                HStack {
                    Text("Exercises")
                    Spacer()
                    if exercises.count > 1 || editMode.isEditing {
                        Button(editMode.isEditing ? "Done" : "Reorder") {
                            withAnimation(reduceMotion ? nil : .default) {
                                editMode = editMode.isEditing ? .inactive : .active
                            }
                        }
                        .font(.caption.bold())
                    }
                }
            } footer: {
                let pending = template.exercisesNeedingSetup
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    if exercises.count > 1 {
                        Text("Swipe right on an exercise to link or unlink the next one in a superset.")
                    }
                    if !pending.isEmpty {
                        Text("Set up \(pending.map(\.name).joined(separator: ", ")) before logging. Optional exercises can be left unconfigured.")
                    }
                }
            }
            .listRowBackground(Theme.card)

            SplitVolumePreview(template: template)

            Section("Notes") {
                TextField("Notes for this day", text: $template.notes, axis: .vertical)
            }
            .listRowBackground(Theme.card)

            Section {
                Group {
                    if let open = openSessions.first {
                        Button { liveSession = open } label: {
                            Label("Resume open workout", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                    } else {
                        StartWorkoutButton(template: template, onStart: { liveSession = $0 }) {
                            Label("Start \(template.name)", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .disabled(!template.isReadyToLog)
                    }
                }
                .buttonStyle(.primaryAction)
                .listRowBackground(Theme.clear)
            }
        }
        .themedList()
        .environment(\.editMode, $editMode)
        .navigationTitle("Day \(template.order + 1)")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingAdd) { ExerciseLibraryPicker(purpose: .add(template)) }
        .fullScreenCover(item: $liveSession) { WorkoutSessionView(session: $0) }
    }

    private func linkAction(after exercise: TemplateExercise, next: TemplateExercise, linked: Bool) -> some View {
        Button {
            template.toggleSupersetLink(after: exercise)
        } label: {
            Label(linked ? "Unlink next" : "Link next", systemImage: "link")
        }
        .tint(linked ? Theme.warning : Theme.accent)
        .accessibilityLabel(linked ? "Unlink \(next.name)" : "Link with \(next.name)")
    }

    private func deleteExercises(_ exercises: [TemplateExercise]) {
        for exercise in exercises {
            template.removeExercise(exercise, context: context)
        }
        Haptics.destructiveAction()
    }
}

struct ExerciseRow: View {
    let exercise: TemplateExercise
    let linkedToNext: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            HStack {
                Text(exercise.name).font(.body.weight(.medium))
                if exercise.isOptional {
                    Text("Optional").font(.caption2).foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, Theme.Spacing.small)
                        .background(Capsule().strokeBorder(Theme.secondaryText.opacity(0.5)))
                }
            }
            HStack(spacing: Theme.Spacing.xSmall) {
                Text(exercise.prescriptionSummary)
                    .foregroundStyle(exercise.isConfigured ? Theme.secondaryText : Theme.warning)
                if let m = exercise.primaryMuscle { Text("· \(m.displayName)").foregroundStyle(Theme.secondaryText) }
            }
            .font(Theme.Typography.digits(.caption))
            if linkedToNext {
                Label("Linked to next", systemImage: "link")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}
struct WeekdayPicker: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Binding var selection: [Weekday]

    var body: some View {
        let columnCount = textSize.isAccessibilitySize ? 3 : Weekday.mondayFirst.count
        let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.xSmall), count: columnCount)
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text("Weekdays (optional)").font(.caption).foregroundStyle(Theme.secondaryText)
            LazyVGrid(columns: columns, spacing: Theme.Spacing.xSmall) {
                ForEach(Weekday.mondayFirst) { day in
                    let on = selection.contains(day)
                    Button {
                        if on { selection.removeAll { $0 == day } } else { selection.append(day) }
                    } label: {
                        Text(day.shortName.prefix(2))
                            .font(.caption.bold())
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .frame(maxWidth: .infinity, minHeight: Theme.tapTarget)
                            .background(on ? Theme.accent : Theme.control,
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                            .foregroundStyle(on ? Theme.onAccent : Theme.text)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.fullName)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}
