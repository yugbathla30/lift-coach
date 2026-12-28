import SwiftUI
import SwiftData

struct WorkoutsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(WeeklyReportReminder.self) private var reportReminder
    @Query(sort: \WorkoutProgram.createdAt) private var programs: [WorkoutProgram]
    @AppStorage("weightUnit") private var weightUnit = "kg"
    @AppStorage(WorkoutCheckInSettings.readinessKey) private var offersReadinessCheckIn = true
    @AppStorage(DeloadSettings.intervalKey) private var deloadIntervalWeeks = FatigueMonitor.defaultIntervalWeeks
    @AppStorage(WeeklyReportNotification.preferenceKey) private var weeklyReminderEnabled = false
    @State private var referenceDate = Date.now

    private var active: WorkoutProgram? { programs.first(where: \.isActive) ?? programs.first }

    var body: some View {
        NavigationStack {
            List {
                if let program = active {
                    ProgramSection(program: program)
                    if !program.templates.isEmpty {
                        DeloadSection(program: program, referenceDate: $referenceDate)
                    }
                } else {
                    ContentUnavailableView("No workout program", systemImage: "dumbbell",
                                           description: Text("Restore a workout program from a backup."))
                        .listRowBackground(Theme.card)
                }

                BackupSection()

                Section("Settings") {
                    Picker("Weight unit", selection: $weightUnit) {
                        Text("kg").tag("kg")
                        Text("lb").tag("lb")
                    }
                    NavigationLink("Bar & plates") { PlateSettingsView() }
                    NavigationLink("Weekly volume targets") { VolumeTargetsView() }
                    Toggle("Readiness check-in", isOn: $offersReadinessCheckIn)
                    Toggle(isOn: $weeklyReminderEnabled) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Text("Weekly report reminder")
                            Text("Sunday at 8:00 PM · Asia/Kolkata")
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    if weeklyReminderEnabled && reportReminder.status == .permissionNeeded {
                        Text("Allow WorkoutTracker notifications in iOS Settings.")
                            .font(.caption).foregroundStyle(Theme.warning)
                    } else if weeklyReminderEnabled && reportReminder.status == .failed {
                        Text("The reminder couldn’t be scheduled.")
                            .font(.caption).foregroundStyle(Theme.warning)
                    }
                    Stepper(value: $deloadIntervalWeeks, in: 1...Int.max) {
                        LabeledContent("Deload interval", value: "\(deloadIntervalWeeks) wk")
                    }
                    if programs.count > 1 {
                        Picker("Active program", selection: Binding(
                            get: { active?.id },
                            set: { id in programs.forEach { $0.isActive = ($0.id == id) } }
                        )) {
                            ForEach(programs) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Workouts")
            .navigationDestination(for: WorkoutTemplate.self) { TemplateEditorView(template: $0) }
            .navigationDestination(for: TemplateExercise.self) { ExerciseEditorView(exercise: $0) }
            .toolbar { EditButton() }
            .onAppear { referenceDate = .now }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { referenceDate = .now }
            }
        }
    }
}

private struct ProgramSection: View {
    @Environment(\.modelContext) private var context
    @Bindable var program: WorkoutProgram
    @State private var deletionError: String?

    var body: some View {
        Section {
            TextField("Program name", text: $program.name).font(.headline)
            Picker("Schedule", selection: Binding(get: { program.scheduleMode },
                                                  set: { program.scheduleMode = $0 })) {
                Text("Sequential split").tag(ScheduleMode.sequential)
                Text("Assigned weekdays").tag(ScheduleMode.weekdays)
            }
        } footer: {
            Text(program.scheduleMode == .sequential
                 ? "Days run in order whenever you train. Days off are never counted as missed."
                 : "Assign weekdays inside each day. Unassigned days are rest days, never missed workouts.")
        }
        .listRowBackground(Theme.card)

        Section("Days") {
            if program.templates.isEmpty {
                Text("Use Add day to set up your split.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(program.orderedTemplates) { template in
                NavigationLink(value: template) { TemplateRow(template: template) }
                    .swipeActions(edge: .leading) {
                        Button("Duplicate") { duplicate(template) }.tint(Theme.duplicateAction)
                    }
            }
            .onMove(perform: move)
            .onDelete(perform: delete)

            Button {
                let t = WorkoutTemplate(name: "New Day", category: "",
                                        order: program.templates.count)
                context.insert(t)
                t.program = program
            } label: { Label("Add day", systemImage: "plus") }
        }
        .listRowBackground(Theme.card)
        .alert("Couldn’t delete workout day", isPresented: Binding(
            get: { deletionError != nil }, set: { if !$0 { deletionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deletionError ?? "")
        }
    }

    private func move(_ offsets: IndexSet, _ dest: Int) {
        var ordered = program.orderedTemplates
        ordered.move(fromOffsets: offsets, toOffset: dest)
        for (i, t) in ordered.enumerated() { t.order = i }
    }

    private func delete(_ offsets: IndexSet) {
        let ordered = program.orderedTemplates
        let doomed = offsets.map { ordered[$0] }
        do {
            try CalendarPlanning.deleteTemplates(doomed, from: program, in: context)
            Haptics.destructiveAction()
        } catch {
            deletionError = error.localizedDescription
        }
    }

    private func duplicate(_ template: WorkoutTemplate) {
        let copy = WorkoutTemplate(name: template.name + " (copy)", category: template.category,
                                   order: template.order + 1)
        for t in program.templates where t.order > template.order { t.order += 1 }
        context.insert(copy)
        copy.program = program
        for ex in template.orderedExercises {
            let c = ex.makeCopy()
            context.insert(c)
            c.template = copy
        }
    }
}

private struct TemplateRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .headline) private var badgeSize: CGFloat = 28
    let template: WorkoutTemplate

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.small))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.medium))
        layout {
            HStack {
                Text("\(template.order + 1)")
                    .font(Theme.Typography.digits(.headline))
                    .frame(minWidth: badgeSize, minHeight: badgeSize)
                    .background(Theme.accent.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(template.name).font(.headline)
                    HStack(spacing: Theme.Spacing.small) {
                        Text(template.category)
                        if !template.weekdays.isEmpty {
                            Text("· " + template.weekdays.map(\.shortName).joined(separator: ", "))
                        }
                    }
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            let pending = template.exercisesNeedingSetup.count
            if pending > 0 {
                Text("\(pending) to set up")
                    .font(.caption2.bold())
                    .foregroundStyle(Theme.warning)
                    .padding(.horizontal, Theme.Spacing.small).padding(.vertical, Theme.Spacing.tight)
                    .background(Theme.warning.opacity(0.15), in: Capsule())
            }
        }
    }
}
