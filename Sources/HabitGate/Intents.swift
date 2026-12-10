import AppIntents
import Foundation

// MARK: - Shortcuts and Spotlight actions
//
// "Log Habit", "Mark Habit Done" and "Start or Pause Timer" show up in the Shortcuts app and in Spotlight,
// so you can tick off Read without opening the window.

struct HabitEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
    static let defaultQuery = HabitQuery()

    let id: UUID
    let name: String
    let emoji: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(emoji) \(name)")
    }

    @MainActor init(_ h: Habit) { id = h.id; name = h.name; emoji = h.emoji }
}

struct HabitQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [UUID]) async throws -> [HabitEntity] {
        AppStore.shared.habits.filter { identifiers.contains($0.id) }.map(HabitEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [HabitEntity] {
        AppStore.shared.habits.filter { $0.name.localizedCaseInsensitiveContains(string) }.map(HabitEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [HabitEntity] {
        AppStore.shared.habits.map(HabitEntity.init)
    }
}

enum HabitIntentError: Error, CustomLocalizedStringResourceConvertible {
    case missing, automatic
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .missing: return "That habit no longer exists in HabitGate."
        case .automatic: return "This habit is counted from Screen Time, so it can't be logged by hand."
        }
    }
}

@MainActor
private func lookUp(_ e: HabitEntity) throws -> Habit {
    guard let h = AppStore.shared.habit(e.id) else { throw HabitIntentError.missing }
    if h.kind == .appUsage || h.kind == .websiteUsage { throw HabitIntentError.automatic }
    return h
}

@MainActor
private func status(_ h: Habit) -> String {
    let store = AppStore.shared
    if store.isComplete(h) { return "\(h.name) is done for today." }
    let p = store.progress(h)
    switch h.kind {
    case .check: return "\(h.name) isn't done yet."
    case .timer: return "\(h.name): \(formatAmount(p.rounded(.down))) of \(formatAmount(h.target)) minutes."
    default: return "\(h.name): \(formatAmount(p)) of \(formatAmount(h.target)) \(h.unit)."
    }
}

struct LogHabitIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Habit"
    static let description = IntentDescription("Adds progress to a habit in HabitGate, such as pages read or reps done.")

    @Parameter(title: "Habit") var habit: HabitEntity
    @Parameter(title: "Amount", description: "How much to add. Leave empty for one step.") var amount: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) for \(\.$habit)")
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let h = try lookUp(habit)
        let store = AppStore.shared
        if h.kind == .check { store.setProgress(h.id, 1) }
        else { store.addProgress(h.id, amount ?? HabitActions.step(h)) }
        return .result(dialog: "\(status(h))")
    }
}

struct CompleteHabitIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Habit Done"
    static let description = IntentDescription("Marks a HabitGate habit as done for today.")

    @Parameter(title: "Habit") var habit: HabitEntity

    static var parameterSummary: some ParameterSummary { Summary("Mark \(\.$habit) done") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let h = try lookUp(habit)
        let store = AppStore.shared
        if store.runningTimerHabit == h.id { store.commitTimer() }
        store.setProgress(h.id, max(store.progress(h), h.target))
        return .result(dialog: "\(status(h))")
    }
}

struct ToggleTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start or Pause Habit Timer"
    static let description = IntentDescription("Starts a focus-timer habit in HabitGate, or pauses it if it's running.")

    @Parameter(title: "Habit") var habit: HabitEntity

    static var parameterSummary: some ParameterSummary { Summary("Start or pause \(\.$habit)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let h = try lookUp(habit)
        let store = AppStore.shared
        store.toggleTimer(h.id)
        return .result(dialog: store.runningTimerHabit == h.id ? "Started \(h.name)." : "Paused. \(status(h))")
    }
}

struct HabitsLeftIntent: AppIntent {
    static let title: LocalizedStringResource = "Habits Left Today"
    static let description = IntentDescription("Says which HabitGate habits are still to do today.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let store = AppStore.shared
        let left = store.habits.filter { !store.isComplete($0) }
        let text = left.isEmpty ? "All habits are done. Everything's open."
            : "\(left.count) left: \(Copy.list(left.map(\.name)))."
        return .result(value: left.count, dialog: "\(text)")
    }
}

struct HabitGateShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogHabitIntent(),
                    phrases: ["Log \(\.$habit) in \(.applicationName)", "Log a habit in \(.applicationName)"],
                    shortTitle: "Log Habit", systemImageName: "plus.circle")
        AppShortcut(intent: CompleteHabitIntent(),
                    phrases: ["Mark \(\.$habit) done in \(.applicationName)", "Finish a habit in \(.applicationName)"],
                    shortTitle: "Mark Done", systemImageName: "checkmark.circle")
        AppShortcut(intent: ToggleTimerIntent(),
                    phrases: ["Start \(\.$habit) in \(.applicationName)"],
                    shortTitle: "Start Timer", systemImageName: "timer")
        AppShortcut(intent: HabitsLeftIntent(),
                    phrases: ["What's left in \(.applicationName)", "Habits left in \(.applicationName)"],
                    shortTitle: "Habits Left", systemImageName: "checklist")
    }
}
