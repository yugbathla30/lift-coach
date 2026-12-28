import SwiftUI
import SwiftData

/// Pick a date → see what you did that day, or choose which split day you're doing and see
/// "last time" vs "this time" for every exercise before starting.
struct CalendarView: View {
    @Environment(\.scenePhase) private var scenePhase

    @State private var today = Calendar.current.startOfDay(for: .now)
    @State private var selectedDate = Calendar.current.startOfDay(for: .now)
    @State private var month = CalendarMath.startOfMonth(.now)

    var body: some View {
        CalendarContent(today: today, selectedDate: $selectedDate, month: $month)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshToday() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                refreshToday()
            }
    }

    /// Moves a calendar left on "today" along with the date, so today's workout isn't logged to yesterday.
    private func refreshToday() {
        let now = Calendar.current.startOfDay(for: .now)
        guard now != today else { return }
        if selectedDate == today {
            selectedDate = now
            month = CalendarMath.startOfMonth(now)
        }
        today = now
    }
}

private struct CalendarContent: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutProgram.createdAt) private var programs: [WorkoutProgram]
    @Query private var plans: [PlannedWorkout]
    @Query private var daySessions: [WorkoutSession]
    @Query private var recentCompletions: [WorkoutSession]
    @Query(WorkoutSession.openWorkout) private var openSessions: [WorkoutSession]
    @Binding private var selectedDate: Date
    @Binding private var month: Date

    @State private var chosenTemplateID: UUID?
    @State private var presentedSession: WorkoutSession?
    @State private var choosingPlan = false
    @State private var movingPlan: PlannedWorkout?
    @State private var planningError: String?

    let today: Date
    private let cal = Calendar.current
    private var program: WorkoutProgram? { programs.first(where: \.isActive) ?? programs.first }
    private var templates: [WorkoutTemplate] { program?.orderedTemplates ?? [] }
    private var openSession: WorkoutSession? { openSessions.first }

    init(today: Date, selectedDate: Binding<Date>, month: Binding<Date>) {
        self.today = today
        _selectedDate = selectedDate
        _month = month

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: selectedDate.wrappedValue)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        _daySessions = Query(filter: #Predicate<WorkoutSession> {
            $0.startedAt >= start && $0.startedAt < end && $0.completedAt != nil
        }, sort: \WorkoutSession.startedAt)
        _recentCompletions = Query(WorkoutSession.recentCompleted(before: start < today ? start : .distantFuture,
                                                                limit: 30))

        let monthStart = CalendarMath.startOfMonth(month.wrappedValue, calendar: calendar)
        let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart
        let agendaEnd = calendar.date(byAdding: .day, value: 7, to: today) ?? today
        let monthStartKey = PlanDay.key(for: monthStart, calendar: calendar)
        let monthEndKey = PlanDay.key(for: monthEnd, calendar: calendar)
        let todayKey = PlanDay.key(for: today, calendar: calendar)
        let agendaEndKey = PlanDay.key(for: agendaEnd, calendar: calendar)
        let selectedKey = PlanDay.key(for: start, calendar: calendar)
        _plans = Query(filter: #Predicate<PlannedWorkout> {
            ($0.day >= monthStartKey && $0.day < monthEndKey)
                || ($0.day >= todayKey && $0.day < agendaEndKey)
                || $0.day == selectedKey
        })
    }

    var body: some View {
        let templateByID = Dictionary(templates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let programPlans = plans.filter { $0.programID == program?.id && templateByID[$0.templateID] != nil }
        let plansByDay = Dictionary(programPlans.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        let plan = plansByDay[PlanDay.key(for: selectedDate, calendar: cal)]
        let done = daySessions
        let openPlan = plan.flatMap { $0.completedSession(in: done, calendar: cal) == nil ? $0 : nil }
        let suggestion = suggestion(for: openPlan)
        let workoutDate = proposedWorkoutDate

        NavigationStack {
            List {
                if InstallExpiry.shouldWarn {
                    Section {
                        Label(InstallExpiry.warningText, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundStyle(Theme.warning)
                    }
                    .listRowBackground(Theme.card)
                }
                Section {
                    MonthGridLoader(month: $month, selected: $selectedDate, plannedDays: Set(plansByDay.keys))
                        .card(padding: Theme.Spacing.medium)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Theme.clear)
                }

                FirstRunHint(key: "calendar", title: "Planning workouts",
                             message: "Pick a date to plan a workout. Select a past date to log a workout you missed entering.")

                if !templates.isEmpty {
                    Section {
                        NextSevenDays(today: today, calendar: cal, plans: plansByDay, templates: templateByID,
                                      onSelect: select)
                    }
                    .listRowBackground(Theme.card)
                    planSection(plan, done: done, templates: templateByID)
                }

                if done.isEmpty && !isFuture {
                    Text("No workouts logged for \(dayTitle).")
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Theme.card)
                } else {
                    ForEach(done) { session in
                        CompletedSessionSection(session: session) { presentedSession = session }
                    }
                }

                if let template = resolvedTemplate(suggestion?.template) {
                    Section {
                        DayChooser(templates: templates, upNextID: suggestion?.template.id,
                                   selection: Binding(get: { template.id },
                                                      set: { chosenTemplateID = $0 }))
                                .listRowInsets(EdgeInsets(top: Theme.Spacing.medium, leading: Theme.Spacing.large,
                                                         bottom: Theme.Spacing.medium, trailing: Theme.Spacing.large))
                    } header: {
                        Text(done.isEmpty ? "Workout for \(dayTitle)" : "Another workout on \(dayTitle)?")
                    } footer: {
                        if let suggestion { Text(suggestionReason(suggestion)) }
                    }
                    .listRowBackground(Theme.card)

                    Section { startButton(for: template) }
                        .listRowBackground(Theme.clear)

                    Section {
                        if template.exercises.isEmpty {
                            Text("Add exercises to \(template.name) to see your targets here.")
                                .foregroundStyle(Theme.secondaryText)
                        }
                        ForEach(template.orderedExercises) { ex in
                            NavigationLink(value: ex) {
                                ExercisePreviewRow(exercise: ex, asOf: cutoff, scheduledDate: workoutDate)
                            }
                        }
                    } header: {
                        HStack {
                            Text("\(template.name) · last time → this time")
                            Spacer()
                            NavigationLink("Edit day", value: template).font(.caption.bold()).textCase(nil)
                        }
                    }
                    .listRowBackground(Theme.card)

                } else {
                    ContentUnavailableView(program == nil ? "No active program" : "No workout days",
                                           systemImage: "calendar.badge.exclamationmark")
                        .listRowBackground(Theme.card)
                }
            }
            .themedList()
            .navigationTitle("Calendar")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Today") { select(today) }
                }
            }
            .navigationDestination(for: WorkoutTemplate.self) { TemplateEditorView(template: $0) }
            .navigationDestination(for: TemplateExercise.self) { ExerciseEditorView(exercise: $0) }
            .fullScreenCover(item: $presentedSession) { WorkoutSessionView(session: $0) }
            .confirmationDialog("Choose a workout", isPresented: $choosingPlan, titleVisibility: .visible) {
                ForEach(templates) { template in
                    Button(template.name) { schedule(template) }
                }
            }
            .sheet(item: $movingPlan) { plan in
                if let date = PlanDay.date(for: plan.day, calendar: cal) {
                    MoveWorkoutPlanSheet(originalDate: date) { destination in
                        try CalendarPlanning.move(plan, to: destination, in: context, calendar: cal)
                        AutoBackup.runQuietly(context: context)
                        select(destination)
                    }
                }
            }
            .alert("Couldn’t update plan", isPresented: Binding(
                get: { planningError != nil }, set: { if !$0 { planningError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(planningError ?? "")
            }
            .onChange(of: selectedDate) { _, _ in chosenTemplateID = nil }
            .onChange(of: program?.id) { _, _ in chosenTemplateID = nil }
        }
    }

    @ViewBuilder
    private func planSection(_ plan: PlannedWorkout?, done: [WorkoutSession], templates: [UUID: WorkoutTemplate]) -> some View {
        Section("Plan for \(dayTitle)") {
            if let plan, let template = templates[plan.templateID] {
                let completed = plan.completedSession(in: done, calendar: cal) != nil
                LabeledContent(template.name, value: completed ? "Completed" : "Planned")
                if !completed {
                    Button { movingPlan = plan } label: {
                        Label("Move plan", systemImage: "calendar.badge.clock")
                    }
                    Button(role: .destructive) { remove(plan) } label: {
                        Label("Remove plan", systemImage: "trash")
                            .foregroundStyle(Theme.danger)
                    }
                }
            } else {
                Button { choosingPlan = true } label: {
                    Label("Plan this day", systemImage: "calendar.badge.plus")
                }
            }
        }
        .listRowBackground(Theme.card)
    }

    private func select(_ date: Date) {
        selectedDate = cal.startOfDay(for: date)
        month = CalendarMath.startOfMonth(date, calendar: cal)
        chosenTemplateID = nil
    }

    private func schedule(_ template: WorkoutTemplate) {
        do {
            try CalendarPlanning.schedule(template, on: selectedDate, in: context, calendar: cal)
            chosenTemplateID = nil
            AutoBackup.runQuietly(context: context)
        } catch {
            planningError = error.localizedDescription
        }
    }

    private func remove(_ plan: PlannedWorkout) {
        do {
            try CalendarPlanning.remove(plan, in: context, calendar: cal)
            Haptics.destructiveAction()
            AutoBackup.runQuietly(context: context)
        } catch {
            planningError = error.localizedDescription
        }
    }

    // MARK: Derived state

    private var isToday: Bool { selectedDate == today }
    private var isFuture: Bool { selectedDate > today }

    /// History is evaluated as of the selected day (so back-filling a past date uses what came before it).
    private var cutoff: Date? {
        isToday || isFuture ? nil : selectedDate
    }

    private var dayTitle: String {
        if isToday { return "today" }
        if cal.isDateInYesterday(selectedDate) { return "yesterday" }
        if cal.isDateInTomorrow(selectedDate) { return "tomorrow" }
        return selectedDate.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    private func suggestion(for plan: PlannedWorkout?) -> SplitScheduler.Suggestion? {
        guard let program else { return nil }
        return SplitScheduler.suggestion(for: program, on: selectedDate, plan: plan,
                                         after: recentCompletions.first { $0.template?.program?.id == program.id },
                                         calendar: cal)
    }

    private func suggestionReason(_ suggestion: SplitScheduler.Suggestion) -> String {
        let day = suggestion.template.order + 1
        switch suggestion.source {
        case .plan: return "Day \(day) is planned for this date."
        case .weekday: return "Day \(day) is assigned to this weekday."
        case .rotation: return "Day \(day) is next in your rotation."
        }
    }

    private func resolvedTemplate(_ suggested: WorkoutTemplate?) -> WorkoutTemplate? {
        if let id = chosenTemplateID, let t = templates.first(where: { $0.id == id }) { return t }
        return suggested ?? templates.first
    }


    // MARK: Start / log

    private var proposedWorkoutDate: Date {
        if isToday { return .now }
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: selectedDate) ?? selectedDate
        // Keep several workouts back-filled on one day in the order they were logged.
        guard let last = daySessions.last?.startedAt, last >= noon else { return noon }
        let next = last.addingTimeInterval(60)
        return cal.isDate(next, inSameDayAs: selectedDate) ? next : last
    }

    @ViewBuilder private func startButton(for template: WorkoutTemplate) -> some View {
        if let open = openSession {
            Button { presentedSession = open } label: {
                Label("Resume \(open.templateNameSnapshot)", systemImage: "play.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.primaryAction)
        } else if isFuture {
            Label("You can start this on the day", systemImage: "clock")
                .frame(maxWidth: .infinity).foregroundStyle(Theme.secondaryText)
        } else if !template.isReadyToLog {
            NavigationLink(value: template) {
                Label("Set up \(template.exercisesNeedingSetup.count) exercise(s) first", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.secondaryAction)
        } else {
            StartWorkoutButton(template: template, date: { proposedWorkoutDate }, onStart: { presentedSession = $0 }) {
                Label(isToday ? "Start \(template.name)" : "Log \(template.name) for \(dayTitle)",
                      systemImage: isToday ? "play.fill" : "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.primaryAction)
        }
    }
}

// MARK: - Exercise preview: last time vs this time

private struct ExercisePreviewRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.calendar) private var calendar
    let exercise: TemplateExercise
    let asOf: Date?
    let scheduledDate: Date

    var body: some View {
        let deload: DeloadWeekGenerator.Scope? = if exercise.template?.program?.deloadWeek(at: scheduledDate) != nil {
            .week
        } else {
            DeloadService.hasAvailableMicroDeload(for: exercise, on: scheduledDate) ? .lift : nil
        }
        let progress = exercise.snapshot(before: asOf, using: exercise.prescription(on: scheduledDate, calendar: calendar),
                                         deload: deload)
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.medium))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Spacing.large))
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            HStack {
                Text(exercise.name).font(.body.weight(.semibold))
                if exercise.isOptional { Text("optional").font(.caption2).foregroundStyle(Theme.secondaryText) }
            }
            if !exercise.isConfigured {
                Label("Needs setup – tap to add sets, reps and weight", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(Theme.warning)
            } else {
                layout {
                    column(title: "Last time",
                           value: progress.previous?.setsDescription ?? "First time",
                           detail: progress.previous.map { $0.date.formatted(.dateTime.day().month(.abbreviated)) },
                           tint: Theme.secondaryText)
                    if !textSize.isAccessibilitySize {
                        Image(systemName: "arrow.right")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.top, Theme.Spacing.large)
                            .accessibilityHidden(true)
                    }
                    column(title: "This time",
                           value: RecommendationText.headline(progress.recommendation, mode: exercise.trackingMode),
                           detail: nil, tint: Theme.accent)
                }
                Text(progress.recommendation.message)
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, Theme.Spacing.tight)
    }

    private func column(title: String, value: String, detail: String?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            Text(title.uppercased()).font(.caption2.bold()).foregroundStyle(Theme.secondaryText)
            Text(value).font(Theme.Typography.digits(.subheadline)).foregroundStyle(tint)
            if let detail { Text(detail).font(.caption2).foregroundStyle(Theme.secondaryText) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - What was done on a date

private struct CompletedSessionSection: View {
    let session: WorkoutSession
    let onEdit: () -> Void

    var body: some View {
        let performedLogs = session.orderedLogs.compactMap { log in log.performedSession.map { (log, $0) } }
        Section {
            Button(action: onEdit) {
                Label("Edit or resume", systemImage: "square.and.pencil")
            }
            if performedLogs.isEmpty {
                Text("No working sets recorded.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(performedLogs, id: \.0.id) { log, performed in
                let summary = ExerciseHistory.summarize(performed, mode: log.trackingMode)
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(log.exerciseNameSnapshot).font(.subheadline.weight(.medium))
                    Text(summary.setsDescription).font(Theme.Typography.digits(.caption))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            if !session.notes.isEmpty {
                Text(session.notes).font(.footnote).foregroundStyle(Theme.secondaryText)
            }
        } header: {
            HStack {
                Circle().fill(Theme.workoutDayColor(for: session.template?.order ?? session.templateOrderSnapshot))
                    .frame(width: Theme.Spacing.medium, height: Theme.Spacing.medium)
                    .accessibilityHidden(true)
                Text("Done: \(session.templateNameSnapshot)")
                Spacer()
                if session.totalVolume > 0 {
                    Text("Vol \(WeightFormat.string(session.totalVolume)) × reps").textCase(nil)
                }
            }
        }
        .listRowBackground(Theme.card)
    }
}

// MARK: - Day chooser chips

private struct DayChooser: View {
    let templates: [WorkoutTemplate]
    let upNextID: UUID?
    @Binding var selection: UUID?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.medium) {
                ForEach(templates) { t in
                    let on = selection == t.id
                    let color = Theme.workoutDayColor(for: t.order)
                    Button { selection = t.id } label: {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            HStack(spacing: Theme.Spacing.xSmall) {
                                Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
                                Text("Day \(t.order + 1)").font(.caption2.bold())
                                if t.id == upNextID { Text("UP NEXT").font(.caption2.weight(.heavy)) }
                            }
                            Text(t.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                        .padding(.horizontal, Theme.Spacing.large)
                        .padding(.vertical, Theme.Spacing.medium)
                        .frame(minHeight: Theme.tapTarget)
                        .background(on ? color.opacity(0.22) : Theme.control,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control)
                            .strokeBorder(on ? color : Theme.clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - Month grid

/// Owns a query limited to the visible month, so only that month's workouts are loaded for the dots.
private struct MonthGridLoader: View {
    @Binding var month: Date
    @Binding var selected: Date
    @Query private var monthSessions: [WorkoutSession]
    let plannedDays: Set<String>

    init(month: Binding<Date>, selected: Binding<Date>, plannedDays: Set<String>) {
        _month = month
        _selected = selected
        self.plannedDays = plannedDays
        let start = CalendarMath.startOfMonth(month.wrappedValue)
        let end = Calendar.current.date(byAdding: .month, value: 1, to: start) ?? start
        _monthSessions = Query(filter: #Predicate<WorkoutSession> {
            $0.startedAt >= start && $0.startedAt < end && $0.completedAt != nil
        })
    }

    var body: some View {
        MonthGrid(month: $month, selected: $selected, markers: markers, plannedDays: plannedDays)
    }

    private var markers: [Date: [Color]] {
        var m: [Date: [Color]] = [:]
        for s in monthSessions {
            let day = Calendar.current.startOfDay(for: s.startedAt)
            m[day, default: []].append(Theme.workoutDayColor(for: s.template?.order ?? s.templateOrderSnapshot))
        }
        return m
    }
}

private struct MonthGrid: View {
    @Binding var month: Date
    @Binding var selected: Date
    @ScaledMetric(relativeTo: .callout) private var dayHeight = Theme.tapTarget
    let markers: [Date: [Color]]
    let plannedDays: Set<String>

    private let cal = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.xSmall), count: 7)

    var body: some View {
        VStack(spacing: Theme.Spacing.medium) {
            HStack {
                monthButton(-1, icon: "chevron.left", title: "Previous month")
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Spacer()
                monthButton(1, icon: "chevron.right", title: "Next month")
            }
            .buttonStyle(.plain)

            LazyVGrid(columns: columns, spacing: Theme.Spacing.small) {
                ForEach(Weekday.mondayFirst) { d in
                    Text(String(d.shortName.prefix(2))).font(.caption2.bold()).foregroundStyle(Theme.secondaryText)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .accessibilityLabel(d.fullName)
                }
                ForEach(Array(CalendarMath.gridDays(for: month).enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Theme.clear.frame(height: dayHeight)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let isSelected = cal.isDate(day, inSameDayAs: selected)
        let isToday = cal.isDateInToday(day)
        let dots = markers[day] ?? []
        let dateKey = PlanDay.key(for: day, calendar: cal)
        let isPlanned = plannedDays.contains(dateKey)
        return Button { selected = day } label: {
            VStack(spacing: Theme.Spacing.xSmall) {
                Text("\(cal.component(.day, from: day))")
                    .font(Theme.Typography.digits(.callout.weight(isToday ? .bold : .regular)))
                    .foregroundStyle(isSelected ? Theme.onAccent : (isToday ? Theme.accent : Theme.text))
                    .lineLimit(1).minimumScaleFactor(0.65)
                HStack(spacing: Theme.Spacing.tight) {
                    if isPlanned {
                        Circle().strokeBorder(isSelected ? Theme.onAccent : Theme.accent, lineWidth: 1)
                            .frame(width: 5, height: 5)
                    }
                    ForEach(Array(dots.prefix(3).enumerated()), id: \.offset) { _, c in
                        Circle().fill(isSelected ? Theme.onAccent : c).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: dayHeight)
            .background(isSelected ? Theme.accent : Theme.clear,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control)
                .strokeBorder(isToday && !isSelected ? Theme.accent : Theme.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue([isPlanned ? "Planned" : nil, dots.isEmpty ? nil : "\(dots.count) completed"]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("calendar-day-\(dateKey)")
    }

    private func monthButton(_ offset: Int, icon: String, title: String) -> some View {
        Button {
            if let date = cal.date(byAdding: .month, value: offset, to: month) { month = date }
        } label: {
            Image(systemName: icon)
                .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

// MARK: - Helpers

enum CalendarMath {
    static func startOfMonth(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    /// Monday-first grid for a month: leading nils, then every day (start of day).
    static func gridDays(for month: Date, calendar: Calendar = .current) -> [Date?] {
        let first = startOfMonth(month, calendar: calendar)
        guard let range = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let weekday = calendar.component(.weekday, from: first)      // 1 = Sunday
        let leading = (weekday + 5) % 7                               // Monday-first offset
        let days: [Date?] = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: first) }
        return Array(repeating: nil, count: leading) + days
    }
}
