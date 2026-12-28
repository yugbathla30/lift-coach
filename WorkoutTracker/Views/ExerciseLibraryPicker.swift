import SwiftData
import SwiftUI

struct ExerciseLibraryPicker: View {
    enum Purpose {
        case add(WorkoutTemplate)
        case link(TemplateExercise)

        var title: String {
            switch self {
            case .add: return "Add Exercise"
            case .link: return "Link Exercise"
            }
        }

        var actionTitle: String {
            switch self {
            case .add: return "Add to day"
            case .link: return "Link to this exercise"
            }
        }
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    let purpose: Purpose

    var body: some View {
        let entries = ExerciseLibrary.search(search)
        NavigationStack {
            List {
                if case let .add(template) = purpose {
                    Section {
                        NavigationLink {
                            CustomExerciseForm(template: template, onAdd: { dismiss() })
                        } label: {
                            Label("Create custom exercise", systemImage: "plus")
                        }
                    }
                    .listRowBackground(Theme.card)
                }
                Section("Exercise library") {
                    if entries.isEmpty { ContentUnavailableView.search(text: search) }
                    ForEach(entries) { entry in
                        NavigationLink {
                            details(for: entry)
                        } label: {
                            LibraryExerciseRow(entry: entry)
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Name, muscle or equipment")
            .navigationTitle(purpose.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func details(for entry: ExerciseLibrary.Entry) -> some View {
        List {
            LibraryExerciseDetails(entry: entry)
            Section {
                Button(purpose.actionTitle) {
                    switch purpose {
                    case let .add(template): template.addExercise(from: entry, context: context)
                    case let .link(exercise): exercise.linkLibraryEntry(entry)
                    }
                    dismiss()
                }
                .buttonStyle(.primaryAction)
            }
            .listRowBackground(Theme.clear)
        }
        .themedList()
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LibraryExerciseRow: View {
    let entry: ExerciseLibrary.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            Text(entry.name).font(.body.weight(.medium))
            Text("\(entry.primaryMuscle.displayName) · \(entry.equipment.displayName)")
                .font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(minHeight: Theme.tapTarget, alignment: .leading)
    }
}

struct LibraryExerciseDetails: View {
    let entry: ExerciseLibrary.Entry

    var body: some View {
        Section {
            LabeledContent("Equipment", value: entry.equipment.displayName)
            LabeledContent("Movement pattern", value: entry.pattern.displayName)
            LabeledContent("Primary muscle", value: entry.primaryMuscle.displayName)
            if !entry.secondaryMuscles.isEmpty {
                LabeledContent("Secondary muscles", value: entry.secondaryMuscles.map(\.displayName).joined(separator: ", "))
            }
            if entry.stretchBiased { Label("Stretch-biased", systemImage: "arrow.left.and.right") }
        }
        .listRowBackground(Theme.card)

        Section("Form cues") {
            ForEach(entry.cues, id: \.self) { Text($0) }
        }
        .listRowBackground(Theme.card)
    }
}

private struct CustomExerciseForm: View {
    @Environment(\.modelContext) private var context
    @State private var name = ""
    @State private var mode: TrackingMode = .weightReps
    @State private var primary: MuscleGroup?

    let template: WorkoutTemplate
    let onAdd: () -> Void

    var body: some View {
        let exerciseName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Form {
            Section {
                TextField("Exercise name", text: $name)
                Picker("Tracking", selection: $mode) {
                    ForEach(TrackingMode.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Primary muscle", selection: $primary) {
                    Text("None").tag(MuscleGroup?.none)
                    ForEach(MuscleGroup.allCases) { Text($0.displayName).tag(Optional($0)) }
                }
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Custom Exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    template.addExercise(named: exerciseName, mode: mode, primary: primary, context: context)
                    onAdd()
                }
                .disabled(exerciseName.isEmpty)
            }
        }
    }
}
