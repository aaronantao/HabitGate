import Foundation

// MARK: - Habits

enum HabitKind: String, Codable, CaseIterable, Identifiable {
    case check, count, timer, appUsage, websiteUsage
    var id: String { rawValue }

    var label: String {
        switch self {
        case .check: return "Yes / No"
        case .count: return "Count (pages, cards, reps…)"
        case .timer: return "Focus timer (minutes)"
        case .appUsage: return "Use an app (auto-tracked)"
        case .websiteUsage: return "Use a website (auto-tracked)"
        }
    }

    var icon: String {
        switch self {
        case .check: return "checkmark.circle"
        case .count: return "number.circle"
        case .timer: return "timer"
        case .appUsage: return "app.badge.checkmark"
        case .websiteUsage: return "globe"
        }
    }

    var isAutomatic: Bool { self == .appUsage || self == .websiteUsage }
    var isMinutes: Bool { self == .timer || isAutomatic }
}

struct Habit: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var emoji: String = "✅"
    var kind: HabitKind = .check
    /// Count target, or minutes for timer / app / website habits.
    var target: Double = 1
    var unit: String = ""
    var trackedBundleIDs: [String] = []
    var trackedDomains: [String] = []
    var createdAt = Date()

    var unitLabel: String {
        if kind.isMinutes { return "min" }
        if kind == .check { return "" }
        return unit.isEmpty ? "" : unit
    }
}

// MARK: - Blocks

enum UnlockMode: String, Codable, CaseIterable, Identifiable {
    /// Finish the required habits once → unlocked for the rest of the day.
    case restOfDay
    /// Every time the habit target is reached you bank an unlock worth N minutes.
    case timed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .restOfDay: return "Unlock for the rest of the day"
        case .timed: return "Timed unlocks (re-blocks after a timer)"
        }
    }
}

struct Block: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var isEnabled = true
    var appBundleIDs: [String] = []
    var domains: [String] = []
    var requiredHabitIDs: [UUID] = []
    /// true = all required habits, false = any one of them.
    var requireAll = true
    var unlockMode: UnlockMode = .restOfDay
    var unlockMinutes: Int = 30
    /// Free usage allowed per day before the block engages (an app limit). 0 = none.
    var freeMinutesPerDay: Int = 0
    var scheduleEnabled = false
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday.
    var days: Set<Int> = [2, 3, 4, 5, 6]
    var startMinute: Int = 9 * 60
    var endMinute: Int = 17 * 60
    /// While set and in the future, the block can only be made stricter.
    var commitmentUntil: Date?
    /// Sites that stay open even though a blocked domain covers them (e.g. music.youtube.com under youtube.com).
    var allowedDomains: [String] = []

    var isCommitted: Bool { (commitmentUntil ?? .distantPast) > Date() }

    /// True when this block's websites include `host` and no exception allows it.
    func covers(host: String) -> Bool {
        domains.contains { Domain.matches(host, $0) } && !allowedDomains.contains { Domain.matches(host, $0) }
    }
}

extension Block {
    enum CodingKeys: String, CodingKey {
        case id, name, isEnabled, appBundleIDs, domains, requiredHabitIDs, requireAll, unlockMode, unlockMinutes,
             freeMinutesPerDay, scheduleEnabled, days, startMinute, endMinute, commitmentUntil, allowedDomains
    }

    /// Tolerates fields added in later versions so older saved data still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var b = Block(name: try c.decode(String.self, forKey: .name))
        b.id = try c.decode(UUID.self, forKey: .id)
        b.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        b.appBundleIDs = try c.decodeIfPresent([String].self, forKey: .appBundleIDs) ?? []
        b.domains = try c.decodeIfPresent([String].self, forKey: .domains) ?? []
        b.requiredHabitIDs = try c.decodeIfPresent([UUID].self, forKey: .requiredHabitIDs) ?? []
        b.requireAll = try c.decodeIfPresent(Bool.self, forKey: .requireAll) ?? true
        b.unlockMode = try c.decodeIfPresent(UnlockMode.self, forKey: .unlockMode) ?? .restOfDay
        b.unlockMinutes = try c.decodeIfPresent(Int.self, forKey: .unlockMinutes) ?? 30
        b.freeMinutesPerDay = try c.decodeIfPresent(Int.self, forKey: .freeMinutesPerDay) ?? 0
        b.scheduleEnabled = try c.decodeIfPresent(Bool.self, forKey: .scheduleEnabled) ?? false
        b.days = try c.decodeIfPresent(Set<Int>.self, forKey: .days) ?? [2, 3, 4, 5, 6]
        b.startMinute = try c.decodeIfPresent(Int.self, forKey: .startMinute) ?? 540
        b.endMinute = try c.decodeIfPresent(Int.self, forKey: .endMinute) ?? 1020
        b.commitmentUntil = try c.decodeIfPresent(Date.self, forKey: .commitmentUntil)
        b.allowedDomains = try c.decodeIfPresent([String].self, forKey: .allowedDomains) ?? []
        self = b
    }
}

// MARK: - Usage

struct DayUsage: Codable, Equatable {
    /// bundle id → seconds in foreground
    var apps: [String: Double] = [:]
    /// domain → seconds as the active tab of the frontmost browser
    var sites: [String: Double] = [:]

    var totalApps: Double { apps.values.reduce(0, +) }
}

enum BlockState: Equatable {
    case off
    case outsideSchedule
    case freeTime(remaining: Double)
    case unlockedForDay
    case unlockedUntil(Date)
    case locked(available: Int)
    /// Vacation mode: away from home, so the block is paused.
    case vacation

    var isBlocking: Bool { if case .locked = self { return true }; return false }
}

// MARK: - Helpers

enum Day {
    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ d: Date = Date()) -> String { fmt.string(from: d) }
    static func date(_ k: String) -> Date? { fmt.date(from: k) }

    /// Last `n` day keys, oldest first, ending today.
    static func keys(last n: Int) -> [String] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<n).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.map { key($0) }
    }
}

enum Domain {
    static func normalize(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = t.range(of: "://") { t = String(t[r.upperBound...]) }
        if let i = t.firstIndex(where: { "/?#:".contains($0) }) { t = String(t[..<i]) }
        if t.hasPrefix("www.") { t.removeFirst(4) }
        return t
    }

    static func host(fromURL s: String) -> String? {
        guard let u = URL(string: s), let scheme = u.scheme, ["http", "https"].contains(scheme),
              let h = u.host else { return nil }
        return normalize(h)
    }

    static func matches(_ host: String, _ d: String) -> Bool {
        host == d || host.hasSuffix("." + d)
    }
}

func formatDuration(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m < 1 { return seconds > 0 ? "<1m" : "0m" }
    if m < 60 { return "\(m)m" }
    return "\(m / 60)h \(m % 60)m"
}

func formatAmount(_ v: Double) -> String {
    v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v)
}
