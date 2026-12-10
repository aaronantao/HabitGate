import Foundation
import AppKit

struct SavedState: Codable {
    var habits: [Habit] = []
    var blocks: [Block] = []
    var logs: [String: [String: Double]] = [:]
    var unlockedUntil: [String: Date] = [:]
    var unlocksSpent: [String: [String: Int]] = [:]
    var appNames: [String: String] = [:]
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var habits: [Habit] = []
    @Published var blocks: [Block] = []
    /// day → habit id → progress amount (count or minutes)
    @Published var logs: [String: [String: Double]] = [:]
    /// Usage from macOS Screen Time (not stored by HabitGate).
    @Published var usage: [String: DayUsage] = [:]
    @Published var screenTimeError: String?
    /// False until the first Screen Time read finishes (views show placeholders meanwhile).
    @Published var screenTimeLoaded = false
    /// The app in front and when it got there. Not published: views refresh on `clock`.
    var frontBundle: String?
    var frontSince = Date()
    private var lastScreenTimeRefresh = Date.distantPast
    private var screenTimeInFlight = false
    @Published var unlockedUntil: [String: Date] = [:]
    @Published var unlocksSpent: [String: [String: Int]] = [:]
    @Published var appNames: [String: String] = [:]
    @Published var runningTimerHabit: UUID?
    /// When the running focus timer started; its minutes are added live, then saved on pause.
    @Published var timerStart: Date?
    /// Bumped only when something on screen would change, instead of every second.
    @Published var clock = Date()
    var now: Date { Date() }
    var currentDomain: String?

    private var completedIDs: Set<UUID> = []
    private var openBlockIDs: Set<UUID> = []
    private var transitionsPrimed = false

    private var dirty = false

    static var dataURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HabitGate", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    init() { load() }

    // MARK: Persistence

    func load() {
        guard let data = try? Data(contentsOf: Self.dataURL),
              let s = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        habits = s.habits; blocks = s.blocks; logs = s.logs
        unlockedUntil = s.unlockedUntil; unlocksSpent = s.unlocksSpent; appNames = s.appNames
    }

    func save() {
        let s = SavedState(habits: habits, blocks: blocks, logs: logs,
                           unlockedUntil: unlockedUntil, unlocksSpent: unlocksSpent, appNames: appNames)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(s) { try? data.write(to: Self.dataURL, options: .atomic) }
        dirty = false
    }

    func markDirty() { dirty = true }
    func saveIfDirty() { if dirty { save() } }

    // MARK: Habits

    func progress(_ h: Habit, day: String = Day.key()) -> Double {
        switch h.kind {
        case .appUsage:
            let apps = usage[day]?.apps ?? [:]
            let live = day == Day.key() ? liveSeconds(h.trackedBundleIDs) : 0
            return (h.trackedBundleIDs.reduce(0) { $0 + (apps[$1] ?? 0) } + live) / 60
        case .websiteUsage:
            let sites = usage[day]?.sites ?? [:]
            var secs = 0.0
            for (host, s) in sites where h.trackedDomains.contains(where: { Domain.matches(host, $0) }) { secs += s }
            return secs / 60
        case .timer:
            let logged = logs[day]?[h.id.uuidString] ?? 0
            guard day == Day.key(), runningTimerHabit == h.id, let start = timerStart else { return logged }
            return logged + max(0, now.timeIntervalSince(max(start, Calendar.current.startOfDay(for: now)))) / 60
        default:
            return logs[day]?[h.id.uuidString] ?? 0
        }
    }

    func fraction(_ h: Habit, day: String = Day.key()) -> Double {
        guard h.target > 0 else { return 0 }
        return min(1, progress(h, day: day) / h.target)
    }

    func isComplete(_ h: Habit, day: String = Day.key()) -> Bool { progress(h, day: day) >= h.target }

    func setProgress(_ id: UUID, _ value: Double, save shouldSave: Bool = true) {
        let day = Day.key()
        logs[day, default: [:]][id.uuidString] = max(0, value)
        if shouldSave { save() } else { markDirty() }
        evaluateTransitions()
    }

    func addProgress(_ id: UUID, _ delta: Double, save shouldSave: Bool = true) {
        guard let h = habits.first(where: { $0.id == id }) else { return }
        if h.kind == .timer, runningTimerHabit == id {
            // Keep the running session; only change the logged part.
            let logged = logs[Day.key()]?[id.uuidString] ?? 0
            setProgress(id, logged + delta, save: shouldSave)
        } else {
            setProgress(id, progress(h) + delta, save: shouldSave)
        }
    }

    /// Saves the running timer's minutes into the log.
    func commitTimer() {
        guard let id = runningTimerHabit, let h = habit(id) else { return }
        let total = progress(h)
        runningTimerHabit = nil
        timerStart = nil
        setProgress(id, total, save: false)
    }

    func toggleTimer(_ id: UUID) {
        let wasRunning = runningTimerHabit == id
        commitTimer()
        if !wasRunning { runningTimerHabit = id; timerStart = Date() }
        save()
    }

    func upsert(_ h: Habit) {
        if let i = habits.firstIndex(where: { $0.id == h.id }) { habits[i] = h } else { habits.append(h) }
        save()
    }

    /// Deletes a habit. Its history stays on disk, so undo brings back everything.
    func delete(_ h: Habit, undo: UndoManager? = nil) {
        guard !isHabitLocked(h), let index = habits.firstIndex(where: { $0.id == h.id }) else { return }
        if runningTimerHabit == h.id { commitTimer() }
        let dependents = blocks.filter { $0.requiredHabitIDs.contains(h.id) }.map(\.id)
        habits.remove(at: index)
        for i in blocks.indices { blocks[i].requiredHabitIDs.removeAll { $0 == h.id } }
        save()
        undo?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.restore(h, at: index, requiredBy: dependents, undo: undo) }
        }
        undo?.setActionName("Delete \(h.name)")
    }

    private func restore(_ h: Habit, at index: Int, requiredBy blockIDs: [UUID], undo: UndoManager?) {
        habits.insert(h, at: min(index, habits.count))
        for i in blocks.indices where blockIDs.contains(blocks[i].id) && !blocks[i].requiredHabitIDs.contains(h.id) {
            blocks[i].requiredHabitIDs.append(h.id)
        }
        save()
        undo?.registerUndo(withTarget: self) { store in MainActor.assumeIsolated { store.delete(h, undo: undo) } }
        undo?.setActionName("Delete \(h.name)")
    }

    /// A habit required by a committed block can't be deleted or made easier.
    func isHabitLocked(_ h: Habit) -> Bool {
        blocks.contains { $0.isCommitted && $0.requiredHabitIDs.contains(h.id) }
    }

    func habit(_ id: UUID) -> Habit? { habits.first { $0.id == id } }

    // MARK: Ordering (drag to reorder, Move Up / Move Down)

    func moveHabit(_ id: UUID, by offset: Int, undo: UndoManager? = nil) {
        guard let i = habits.firstIndex(where: { $0.id == id }) else { return }
        moveHabit(id, toIndex: i + offset, undo: undo)
    }

    func moveHabit(_ id: UUID, toIndex target: Int, undo: UndoManager? = nil) {
        guard let i = habits.firstIndex(where: { $0.id == id }) else { return }
        let j = max(0, min(habits.count - 1, target))
        guard i != j else { return }
        habits.insert(habits.remove(at: i), at: j)
        save()
        undo?.registerUndo(withTarget: self) { s in MainActor.assumeIsolated { s.moveHabit(id, toIndex: i, undo: undo) } }
        undo?.setActionName("Move Habit")
    }

    func moveBlock(_ id: UUID, by offset: Int, undo: UndoManager? = nil) {
        guard let i = blocks.firstIndex(where: { $0.id == id }) else { return }
        moveBlock(id, toIndex: i + offset, undo: undo)
    }

    func moveBlock(_ id: UUID, toIndex target: Int, undo: UndoManager? = nil) {
        guard let i = blocks.firstIndex(where: { $0.id == id }) else { return }
        let j = max(0, min(blocks.count - 1, target))
        guard i != j else { return }
        blocks.insert(blocks.remove(at: i), at: j)
        save()
        undo?.registerUndo(withTarget: self) { s in MainActor.assumeIsolated { s.moveBlock(id, toIndex: i, undo: undo) } }
        undo?.setActionName("Move Block")
    }

    // MARK: Blocks

    func upsert(_ b: Block) {
        if let i = blocks.firstIndex(where: { $0.id == b.id }) { blocks[i] = b } else { blocks.append(b) }
        save()
    }

    func delete(_ b: Block, undo: UndoManager? = nil) {
        guard !b.isCommitted, let index = blocks.firstIndex(where: { $0.id == b.id }) else { return }
        blocks.remove(at: index)
        save()
        undo?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                store.blocks.insert(b, at: min(index, store.blocks.count))
                store.save()
                undo?.registerUndo(withTarget: store) { s in MainActor.assumeIsolated { s.delete(b, undo: undo) } }
                undo?.setActionName("Delete \(b.name)")
            }
        }
        undo?.setActionName("Delete \(b.name)")
    }

    func inSchedule(_ b: Block, at date: Date = Date()) -> Bool {
        guard b.scheduleEnabled else { return true }
        let cal = Calendar.current
        let wd = cal.component(.weekday, from: date)
        let minute = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        if b.startMinute <= b.endMinute {
            return b.days.contains(wd) && minute >= b.startMinute && minute < b.endMinute
        }
        // Overnight window, e.g. 22:00 → 06:00
        if minute >= b.startMinute { return b.days.contains(wd) }
        let prev = wd == 1 ? 7 : wd - 1
        return minute < b.endMinute && b.days.contains(prev)
    }

    /// How many unlocks today's habit progress has earned.
    func unlocksEarned(_ b: Block, day: String = Day.key()) -> Int {
        let hs = b.requiredHabitIDs.compactMap { habit($0) }
        guard !hs.isEmpty else { return 0 }
        let counts = hs.map { h -> Int in h.target > 0 ? Int(floor(progress(h, day: day) / h.target + 1e-9)) : 0 }
        if b.unlockMode == .restOfDay {
            return (b.requireAll ? counts.allSatisfy { $0 >= 1 } : counts.contains { $0 >= 1 }) ? 1 : 0
        }
        return b.requireAll ? (counts.min() ?? 0) : counts.reduce(0, +)
    }

    func unlocksAvailable(_ b: Block) -> Int {
        max(0, unlocksEarned(b) - (unlocksSpent[Day.key()]?[b.id.uuidString] ?? 0))
    }

    func usedToday(_ b: Block) -> Double {
        let u = usage[Day.key()] ?? DayUsage()
        var s = b.appBundleIDs.reduce(0) { $0 + (u.apps[$1] ?? 0) } + liveSeconds(b.appBundleIDs)
        for (host, secs) in u.sites where b.covers(host: host) { s += secs }
        return s
    }

    func state(_ b: Block) -> BlockState {
        if !b.isEnabled { return .off }
        // Locked-in blocks stay locked on vacation: a commitment can't be paused.
        if Vacation.shared.active && !b.isCommitted { return .vacation }
        if !inSchedule(b) { return .outsideSchedule }
        if b.unlockMode == .restOfDay && unlocksEarned(b) >= 1 { return .unlockedForDay }
        if b.unlockMode == .timed, let until = unlockedUntil[b.id.uuidString], until > now { return .unlockedUntil(until) }
        let free = Double(b.freeMinutesPerDay * 60) - usedToday(b)
        if free > 0 { return .freeTime(remaining: free) }
        return .locked(available: b.unlockMode == .timed ? unlocksAvailable(b) : 0)
    }

    func spendUnlock(_ b: Block) {
        guard b.unlockMode == .timed, unlocksAvailable(b) > 0 else { return }
        let day = Day.key()
        unlocksSpent[day, default: [:]][b.id.uuidString, default: 0] += 1
        unlockedUntil[b.id.uuidString] = Date().addingTimeInterval(Double(b.unlockMinutes * 60))
        save()
        evaluateTransitions()
    }

    func blockingBlocks(app bundleID: String) -> [Block] {
        blocks.filter { $0.appBundleIDs.contains(bundleID) && state($0).isBlocking }
    }

    func blockingBlocks(host: String) -> [Block] {
        blocks.filter { $0.covers(host: host) && state($0).isBlocking }
    }

    var anyBlocking: Bool { blocks.contains { state($0).isBlocking } }
    var anyCommitted: Bool { blocks.contains { $0.isCommitted && $0.isEnabled } }

    // MARK: Usage

    /// macOS writes a Screen Time entry only when you leave an app, so add the session in progress.
    func liveSeconds(_ bundleIDs: [String]) -> Double {
        guard let f = frontBundle, bundleIDs.contains(f) else { return 0 }
        let since = max(frontSince, Calendar.current.startOfDay(for: now))
        return max(0, now.timeIntervalSince(since))
    }

    /// Reads macOS Screen Time on a background queue; only publishes when the data actually changed.
    func refreshScreenTime(throttle: TimeInterval = 0) {
        guard !screenTimeInFlight, Date().timeIntervalSince(lastScreenTimeRefresh) >= throttle else { return }
        lastScreenTimeRefresh = Date()
        screenTimeInFlight = true
        DispatchQueue.global(qos: .utility).async {
            let snap = SystemScreenTime.load()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let store = AppStore.shared
                    store.screenTimeInFlight = false
                    if store.screenTimeError != snap.error { store.screenTimeError = snap.error }
                    if snap.error == nil && store.usage != snap.byDay { store.usage = snap.byDay }
                    if !store.screenTimeLoaded { store.screenTimeLoaded = true }
                    store.evaluateTransitions()
                }
            }
        }
    }

    // MARK: Refresh + transitions

    /// A cheap fingerprint of everything time-dependent on screen. The tracker bumps `clock` only when it changes.
    func liveSignature() -> String {
        var parts = blocks.map { "\($0.id.uuidString.prefix(4))\(Self.stateKey(state($0)))" }
        if let id = runningTimerHabit, let h = habit(id) { parts.append("t\(Int(progress(h) * 4))") }
        if let f = frontBundle { parts.append("f\(f)\(Int(liveSeconds([f]) / 30))") }
        parts.append(Day.key())
        return parts.joined(separator: "|")
    }

    /// Minute-level key so countdowns don't change the fingerprint every second.
    nonisolated static func stateKey(_ st: BlockState) -> String {
        switch st {
        case .off: return "off"
        case .vacation: return "vacation"
        case .outsideSchedule: return "out"
        case .freeTime(let r): return "free\(Int(r / 60))"
        case .unlockedForDay: return "day"
        case .unlockedUntil(let d): return "until\(Int(d.timeIntervalSinceReferenceDate))"
        case .locked(let a): return "lock\(a)"
        }
    }

    /// Fires feedback when a habit reaches its goal or a block opens (not on launch).
    func evaluateTransitions() {
        let done = Set(habits.filter { isComplete($0) }.map(\.id))
        let open = Set(blocks.filter { b in
            switch state(b) { case .unlockedForDay, .unlockedUntil: return true; default: return false }
        }.map(\.id))
        if transitionsPrimed {
            let newlyOpen = open.subtracting(openBlockIDs)
            if let b = blocks.first(where: { newlyOpen.contains($0.id) }) {
                Feedback.blockOpened(b.name)
            } else if let h = habits.first(where: { done.subtracting(completedIDs).contains($0.id) }) {
                Feedback.habitDone(h.name)
            }
        }
        completedIDs = done; openBlockIDs = open; transitionsPrimed = true
    }

    func appName(_ bundleID: String) -> String {
        if let n = appNames[bundleID] { return n }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    // MARK: URL scheme  (habitgate://log?habit=Read&amount=5)

    func handle(url: URL) {
        guard url.scheme == "habitgate" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let q = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard let key = q["habit"],
              let h = habits.first(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame || $0.id.uuidString == key })
        else { return }
        let amount = Double(q["amount"] ?? "") ?? 1
        switch url.host ?? "" {
        case "log": addProgress(h.id, amount)
        case "set": setProgress(h.id, amount)
        case "complete": setProgress(h.id, max(progress(h), h.target))
        case "timer": toggleTimer(h.id)
        default: break
        }
    }

    // MARK: Sample setup

    func addExampleSetup() {
        let read = Habit(name: "Read", emoji: "📚", kind: .count, target: 10, unit: "pages")
        let focus = Habit(name: "Deep work", emoji: "🧠", kind: .timer, target: 25)
        let move = Habit(name: "Stretch", emoji: "🧘", kind: .check, target: 1)
        habits += [read, focus, move]
        blocks.append(Block(name: "Social media",
                            domains: ["youtube.com", "reddit.com", "x.com", "instagram.com", "tiktok.com", "facebook.com"],
                            requiredHabitIDs: [read.id, focus.id], requireAll: true, unlockMode: .timed, unlockMinutes: 20))
        save()
    }
}
