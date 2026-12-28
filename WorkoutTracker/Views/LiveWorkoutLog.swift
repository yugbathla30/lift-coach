import SwiftUI
import SwiftData

struct LiveWorkoutLog: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.modelContext) private var context
    @Environment(WorkoutRestTimer.self) private var restTimer
    @AppStorage("weightUnit") private var unit = "kg"
    private var plates = PlateSettings()
    @State private var preference: WorkoutFlow.Preference?
    @State private var previousSets: [UUID: [SetLog]] = [:]
    @State private var sheet: SessionSheet?
    @State private var promptedFeedback: Set<UUID> = []
    @State private var recordBaselines: [UUID: PersonalRecords.Baseline] = [:]

    let session: WorkoutSession
    @Binding var notes: String

    var body: some View {
        let exercises = session.orderedLogs
        let focus = currentSet(in: exercises)
        ScrollViewReader { scroll in
            List {
                if textSize >= .xxLarge { sessionBanner(exercises) }
                currentRow(focus, hasExercises: !exercises.isEmpty).id(ScrollTarget.current)

                FirstRunHint(key: "session", title: "Logging sets",
                             message: "Tap Log set to record the displayed target. Swipe the current set to skip it, or tap a completed set to edit it.")

                Section("Exercises") {
                    if exercises.isEmpty {
                        Text("No exercises in this workout.").foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(exercises) { log in
                        exerciseRow(log, current: focus?.log.id == log.id, scroll: scroll)
                    }
                }
                .listRowBackground(Theme.card)

                completedSets(in: exercises)
                WorkoutNotesSection(notes: $notes)
            }
            .themedList()
            .safeAreaInset(edge: .top, spacing: 0) {
                if textSize < .xxLarge { sessionBanner(exercises) }
            }
            .safeAreaInset(edge: .bottom) {
                if let period = restTimer.current(for: session.id) {
                    SessionRestTimer(period: period, nextLog: focus?.log, nextSet: focus?.set, unit: unit,
                                     onAdjust: { restTimer.adjust(by: $0, for: session.id) },
                                     onSkip: { restTimer.cancel(for: session.id) })
                    .id(period.id)
                }
            }
            .onChange(of: focus?.log.id, initial: true) { _, _ in
                if let log = focus?.log { loadPreviousSets(for: log) }
            }
            .onChange(of: focus?.set.id) { _, _ in scrollToCurrent(using: scroll) }
        }
        .task {
            for log in session.exerciseLogs where log.participatesInPersonalRecords
                && log.sets.contains(where: { $0.isCompleted && !$0.isWarmup && !$0.isSkipped }) {
                if Task.isCancelled { return }
                loadRecordBaseline(for: log)
                await Task.yield()
            }
        }
        .sheet(item: $sheet) { request in
            switch request {
            case let .values(log, set, suggestion):
                SetValueEditor(set: set, log: log, unit: unit, suggestion: suggestion, onMarkIncomplete: set.isCompleted ? {
                    set.isCompleted = false
                    set.completionOrder = nil
                    if log.trackingMode.usesReps { set.overridesCoachTarget = true }
                    log.skipped = false
                    preference = .exercise(log.id)
                } : nil)
            case let .plates(set, suggestion):
                let target = PendingSetTarget(set: set, suggestion: suggestion)
                PlateCalculatorSheet(target: target.weight ?? 0, unit: unit, calculator: plates.calculator) { load in
                    target.weight = load
                }
            case let .feedback(log):
                ExerciseFeedbackSheet(log: log)
            case let .swap(log):
                ExerciseSwapSheet(log: log, unit: unit) { updated in
                    previousSets.removeValue(forKey: updated.id)
                    recordBaselines.removeValue(forKey: updated.id)
                    loadPreviousSets(for: updated)
                    preference = .exercise(updated.id)
                }
            }
        }
    }

    @ViewBuilder private func sessionBanner(_ exercises: [ExerciseLog]) -> some View {
        if session.isDeload == true {
            Label("Deload week", systemImage: "arrow.down.circle.fill")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.large)
                .background(Theme.card)
                .listRowBackground(Theme.card)
        } else if session.readinessBannerDismissed != true,
                  exercises.contains(where: { $0.isReadinessAdjusted == true }),
                  let reason = ReadinessAdvisor.reason(for: session.readiness) {
            readinessBanner(reason.banner)
                .listRowBackground(Theme.card)
        }
    }

    private func scrollToCurrent(using scroll: ScrollViewProxy) {
        var transaction = Transaction()
        transaction.disablesAnimations = reduceMotion
        withTransaction(transaction) { scroll.scrollTo(ScrollTarget.current, anchor: .top) }
    }

    private func readinessBanner(_ message: String) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                session.readinessBannerDismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: Theme.tapTarget, height: Theme.tapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss readiness banner")
        }
        .padding(.leading, Theme.Spacing.large)
        .background(Theme.card)
    }

    private func currentSet(in exercises: [ExerciseLog]) -> Focus? {
        guard let step = WorkoutFlow.next(in: flow(for: exercises), preference: preference),
              let log = exercises.first(where: { $0.id == step.exerciseID }),
              let set = log.sets.first(where: { $0.id == step.target.id }) else { return nil }
        return Focus(log: log, set: set)
    }

    private func flow(for exercises: [ExerciseLog]) -> [WorkoutFlow.Exercise] {
        exercises.map { log in
            let sets = log.orderedSets.map { set in
                let state: WorkoutFlow.Target.State = set.isCompleted ? .completed
                    : (set.isPending && !log.skipped ? .pending : .skipped)
                return WorkoutFlow.Target(id: set.id, index: set.index, isWarmup: set.isWarmup, state: state)
            }
            return WorkoutFlow.Exercise(id: log.id, supersetGroup: log.supersetGroup,
                                        restsAfterSets: log.trackingMode != .cardio, sets: sets)
        }
    }

    private func loadPreviousSets(for log: ExerciseLog) {
        guard previousSets[log.id] == nil else { return }
        let movement = log.libraryEntry?.id
        let previous = log.templateExercise?.logs.lazy.filter {
            guard let workout = $0.session, workout.isCompleted, workout.startedAt < session.startedAt,
                  !$0.skipped, !$0.isDeloading, $0.trackingMode == log.trackingMode, $0.libraryEntry?.id == movement
            else { return false }
            return $0.sets.contains(where: \.isCompleted)
        }.max {
            let first = $0.session?.startedAt ?? $0.date
            let second = $1.session?.startedAt ?? $1.date
            return first == second ? $0.order < $1.order : first < second
        }
        previousSets[log.id] = previous?.orderedSets.filter(\.isCompleted) ?? []
    }

    private func currentRow(_ focus: Focus?, hasExercises: Bool) -> some View {
        Group {
            if let focus {
                let log = focus.log
                let set = focus.set
                let earlier = previousSets[log.id]?.first { $0.index == set.index && $0.isWarmup == set.isWarmup }
                SessionCurrentSetRow(set: set, log: log, previous: earlier, unit: unit,
                                     onEdit: { sheet = .values(log, set, $0) },
                                     onPlates: { sheet = .plates(set, $0) },
                                     onSwap: { sheet = .swap(log) },
                                     onComplete: { complete(set, in: log) })
                .id(set.id)
                .swipeActions(edge: .trailing) {
                    Button { skip([set], in: log) } label: { Label("Skip set", systemImage: "forward.end") }
                        .tint(Theme.warning)
                }
            } else {
                Label(hasExercises ? "No sets remaining" : "No sets to log", systemImage: "checkmark.circle")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
            }
        }
        .listRowInsets(EdgeInsets(top: Theme.Spacing.medium, leading: Theme.Spacing.large,
                                  bottom: Theme.Spacing.medium, trailing: Theme.Spacing.large))
        .listRowSeparator(.hidden)
        .listRowBackground(Theme.clear)
    }

    private func skip(_ sets: [SetLog], in log: ExerciseLog) {
        sets.forEach { $0.isSkipped = true }
        didResolve(sets, in: log)
    }

    private func loadRecordBaseline(for log: ExerciseLog) {
        if recordBaselines[log.id] == nil {
            recordBaselines[log.id] = log.recordBaseline(before: session.startedAt)
        }
    }

    private func complete(_ set: SetLog, in log: ExerciseLog) {
        set.completionOrder = log.nextSetCompletionOrder
        set.isCompleted = true
        if log.participatesInPersonalRecords && !set.isWarmup {
            loadRecordBaseline(for: log)
        }
        if records(for: log).contains(where: { $0.setID == set.id }) {
            Haptics.personalRecord()
        } else {
            Haptics.setCompleted()
        }
        didResolve([set], in: log)
        try? context.save()   // a crash or forced quit mid-workout must not lose logged sets
    }

    private func records(for log: ExerciseLog) -> [PersonalRecords.Record] {
        guard let baseline = recordBaselines[log.id] else { return [] }
        return PersonalRecords.detect(log.recordAttempts, against: baseline).records
    }

    private func didResolve(_ sets: [SetLog], in log: ExerciseLog) {
        if preference == .exercise(log.id) { preference = .block(log.id) }
        let exercises = session.orderedLogs
        if let id = WorkoutFlow.restExercise(afterResolving: Set(sets.map(\.id)), in: flow(for: exercises)),
           let source = exercises.first(where: { $0.id == id }) {
            let exercise = source.templateExercise
            let kind = RestExerciseKind.infer(name: source.exerciseNameSnapshot, mode: source.trackingMode,
                                             compoundOverride: source.matchingPlanExercise?.isCompoundOverride
                                                 ?? source.libraryEntry?.pattern.isCompound)
            restTimer.start(for: session.id, seconds: kind.seconds(overriding: exercise?.restSeconds))
        } else if sets.contains(where: \.isCompleted) {
            restTimer.cancel(for: session.id)
        }
        if sets.contains(where: { !$0.isWarmup }), canRate(log), !log.feedback.hasAnswers,
           promptedFeedback.insert(log.id).inserted {
            sheet = .feedback(log)
        }
    }

    private func canRate(_ log: ExerciseLog) -> Bool {
        log.sets.contains { $0.isCompleted && !$0.isWarmup && !$0.isSkipped }
            && !log.sets.contains { $0.isPending && !$0.isWarmup }
    }

    private func exerciseRow(_ log: ExerciseLog, current: Bool, scroll: ScrollViewProxy) -> some View {
        let sets = log.orderedSets
        let pending = sets.filter(\.isPending)
        let skipped = sets.filter { $0.isSkipped && !$0.isCompleted }
        let completed = sets.filter(\.isCompleted)
        let selectable = !pending.isEmpty || !skipped.isEmpty || sets.isEmpty
        return HStack(spacing: Theme.Spacing.medium) {
            if selectable {
                Button {
                    if sets.isEmpty {
                        WorkoutSessionService.addSet(to: log, in: context)
                    } else if pending.isEmpty {
                        skipped.forEach { $0.isSkipped = false }
                    }
                    log.skipped = false
                    preference = .exercise(log.id)
                    scrollToCurrent(using: scroll)
                } label: {
                    exerciseLabel(log, current: current, pending: pending.count, skipped: skipped.count,
                                  completed: completed.count)
                }
                .buttonStyle(.plain)
            } else {
                exerciseLabel(log, current: current, pending: 0, skipped: 0, completed: completed.count)
            }
            if canRate(log) {
                Button { sheet = .feedback(log) } label: {
                    Image(systemName: log.feedback.hasAnswers ? "text.bubble.fill" : "text.bubble")
                        .foregroundStyle(Theme.accent)
                        .frame(width: Theme.tapTarget, height: Theme.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Feedback for \(log.exerciseNameSnapshot)")
            }
            if log.trackingMode != .cardio && !sets.isEmpty {
                Button {
                    WorkoutSessionService.addSet(to: log, in: context)
                    preference = .exercise(log.id)
                    scrollToCurrent(using: scroll)
                } label: {
                    Image(systemName: "plus").foregroundStyle(Theme.accent)
                        .frame(width: Theme.tapTarget, height: Theme.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add set to \(log.exerciseNameSnapshot)")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if WorkoutSessionService.canSwap(log) {
                Button { sheet = .swap(log) } label: { Label("Swap", systemImage: "arrow.left.arrow.right") }
                    .tint(Theme.duplicateAction)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !pending.isEmpty {
                Button("Skip exercise") { skip(pending, in: log) }.tint(Theme.warning)
            }
            if !skipped.isEmpty {
                Button("Resume skipped sets") {
                    skipped.forEach { $0.isSkipped = false }
                    log.skipped = false
                    preference = .exercise(log.id)
                }
                .tint(Theme.duplicateAction)
            }
        }
    }

    private func exerciseLabel(_ log: ExerciseLog, current: Bool, pending: Int, skipped: Int,
                               completed: Int) -> some View {
        let status = [completed > 0 ? "\(completed) done" : nil,
                      pending > 0 ? "\(pending) left" : nil,
                      skipped > 0 ? "\(skipped) skipped" : nil].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            Text(log.exerciseNameSnapshot)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(current ? Theme.accent : Theme.text)
            Text(status.isEmpty ? "Log exercise" : status)
                .font(Theme.Typography.digits(.caption))
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.tapTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func completedSets(in exercises: [ExerciseLog]) -> some View {
        let completedExercises = exercises.filter { $0.sets.contains(where: \.isCompleted) }
        Section("Completed sets") {
            if completedExercises.isEmpty {
                Text("Log a set to review or edit it here.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(completedExercises) { log in
                CompletedSetRows(log: log, baseline: recordBaselines[log.id], unit: unit,
                                 onEdit: { sheet = .values(log, $0, nil) })
            }
        }
        .listRowBackground(Theme.card)
    }

    private struct Focus {
        let log: ExerciseLog
        let set: SetLog
    }

    private enum ScrollTarget: Hashable { case current }

    private enum SessionSheet: Identifiable {
        case values(ExerciseLog, SetLog, SetCoach.Suggestion?), plates(SetLog, SetCoach.Suggestion?)
        case feedback(ExerciseLog), swap(ExerciseLog)

        var id: UUID {
            switch self {
            case let .values(_, set, _), let .plates(set, _): return set.id
            case let .feedback(log), let .swap(log): return log.id
            }
        }
    }
}

private struct SessionCurrentSetRow: View {
    @Environment(\.modelContext) private var context
    private var plates = PlateSettings()
    let set: SetLog
    let log: ExerciseLog
    let previous: SetLog?
    let unit: String
    let onEdit: (SetCoach.Suggestion?) -> Void
    let onPlates: (SetCoach.Suggestion?) -> Void
    let onSwap: () -> Void
    let onComplete: () -> Void

    var body: some View {
        let conversion = PlateSettings.kilogramsPerUnit(unit)
        let suggestion = WorkoutSessionService.nextSetSuggestion(for: set, in: log, using: plates.calculator,
                                                                  kilogramsPerUnit: conversion)
        let canWarmUp = WorkoutSessionService.canAddWarmups(to: log, barWeight: plates.barWeight / conversion)
        let position = SetPosition.byID(in: log.orderedSets)[set.id]
        CurrentSetCard(set: set, log: log, position: position.map { "\($0.label) of \($0.total)" } ?? "Current set",
                       previous: previous, suggestion: suggestion, unit: unit,
                       onEdit: { onEdit(suggestion) }, onPlates: { onPlates(suggestion) },
                       onSwap: WorkoutSessionService.canSwap(log) ? onSwap : nil,
                       onAddWarmups: canWarmUp ? {
                           WorkoutSessionService.addWarmups(to: log, using: plates.calculator,
                                                            kilogramsPerUnit: conversion, in: context)
                       } : nil, onComplete: onComplete)
    }
}

private struct SessionRestTimer: View {
    private var plates = PlateSettings()
    let period: RestPeriod
    let nextLog: ExerciseLog?
    let nextSet: SetLog?
    let unit: String
    let onAdjust: (TimeInterval) -> Void
    let onSkip: () -> Void

    var body: some View {
        RestTimerBanner(period: period, nextTarget: nextTarget, onAdjust: onAdjust, onSkip: onSkip)
    }

    private var nextTarget: String? {
        guard let nextLog, let nextSet else { return nil }
        let suggestion = WorkoutSessionService.nextSetSuggestion(for: nextSet, in: nextLog, using: plates.calculator,
                                                                  kilogramsPerUnit: PlateSettings.kilogramsPerUnit(unit))
        let target = WorkoutSetText.target(for: nextSet, in: nextLog, unit: unit, suggestion: suggestion)
        return "\(nextLog.exerciseNameSnapshot) · \(target)"
    }
}

private struct CompletedSetRows: View {
    @Environment(\.modelContext) private var context
    let log: ExerciseLog
    let baseline: PersonalRecords.Baseline?
    let unit: String
    let onEdit: (SetLog) -> Void

    var body: some View {
        let sets = log.orderedSets
        let positions = SetPosition.byID(in: sets)
        let records = baseline.map { PersonalRecords.detect(log.recordAttempts, against: $0).records } ?? []
        let recordsBySet = Dictionary(grouping: records, by: \.setID)
        ForEach(sets.filter(\.isCompleted)) { set in
            completedRow(set, position: positions[set.id]?.label ?? "Set \(set.number)",
                         records: recordsBySet[set.id] ?? [])
        }
    }

    private func completedRow(_ set: SetLog, position: String, records: [PersonalRecords.Record]) -> some View {
        let tag = set.setType == .working || set.isWarmup ? "" : " · \(set.setType.displayName)"
        return Button { onEdit(set) } label: {
            HStack(spacing: Theme.Spacing.medium) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text("\(log.exerciseNameSnapshot) · \(position)\(tag)").font(.caption)
                    Text(WorkoutSetText.summary(for: set, mode: log.trackingMode, unit: unit))
                        .font(Theme.Typography.digits(.subheadline))
                        .foregroundStyle(Theme.secondaryText)
                    if !records.isEmpty {
                        Label(records.map(\.kind.title).joined(separator: " · "), systemImage: "trophy.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.record)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Theme.tapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                WorkoutSessionService.removeSets([set], from: log, in: context)
                Haptics.destructiveAction()
            } label: { Label("Delete set", systemImage: "trash") }
        }
    }

}

private struct SetPosition {
    let total: Int
    let label: String

    static func byID(in orderedSets: [SetLog]) -> [UUID: Self] {
        var positions: [UUID: Self] = [:]
        for (warmup, sets) in Dictionary(grouping: orderedSets, by: \.isWarmup) {
            let usesRampIndices = sets.first.map { $0.index < 0 } == true
            let numberedByIndex = (!warmup || usesRampIndices) && sets.allSatisfy {
                ($0.index < 0) == usesRampIndices
            }
            let total = numberedByIndex ? sets.last?.number ?? sets.count : sets.count
            let title = warmup ? "Warm-up" : "Set"
            for (offset, set) in sets.enumerated() {
                let number = numberedByIndex ? set.number : offset + 1
                positions[set.id] = SetPosition(total: total, label: "\(title) \(number)")
            }
        }
        return positions
    }
}

struct WorkoutNotesSection: View {
    @Binding var notes: String

    var body: some View {
        Section("Notes") { TextField("Workout notes", text: $notes, axis: .vertical) }
            .listRowBackground(Theme.card)
    }
}
