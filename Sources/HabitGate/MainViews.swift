import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var nav: NavState
    @AppStorage(TextScale.key) private var textScale = 1.0

    var body: some View {
        // The page runs edge to edge; the sidebar floats over its leading edge as a Liquid Glass panel.
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                // Title row, level with the window buttons (the toolbar itself is transparent).
                HStack(spacing: 10) {
                    Text(nav.page.rawValue).font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(height: 52)
                .padding(.leading, nav.sidebarHidden ? 148 : 20)
                .frame(maxWidth: .infinity, alignment: .leading)

                ZStack {
                    switch nav.page {
                    case .today: TodayView()
                    case .habits: HabitsView()
                    case .blocks: BlocksView()
                    case .screenTime: ScreenTimeView()
                    }
                }
                .id(nav.page)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.leading, nav.sidebarHidden ? 0 : FloatingSidebar.width + 16)

            if !nav.sidebarHidden {
                FloatingSidebar(badge: badge, help: help)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background { ZStack { WindowBackdrop(); Theme.paper.opacity(0.45) }.ignoresSafeArea() }
        .motion(.spring(duration: 0.35, bounce: 0), value: nav.sidebarHidden)
        .animation(.easeOut(duration: 0.15), value: nav.page)
        .navigationTitle(nav.page.rawValue)
        .modifier(TransparentToolbar())
        // Next to the window buttons, as in Mac apps. Also keeps the title bar full height on every page.
        .toolbar {
            if #available(macOS 26, *) {
                ToolbarItem(placement: .navigation) { SidebarButton() }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .navigation) { SidebarButton() }
            }
            // With the title drawn in the page, this pushes page actions (New Habit…) to the trailing edge.
            if #available(macOS 26, *) { ToolbarSpacer(.flexible, placement: .navigation) }
        }
        // Editors open from anywhere: the pages, right-click menus, the menu bar and File › New.
        .sheet(item: $nav.editingHabit) { HabitEditor(original: $0).environmentObject(store) }
        .sheet(isPresented: $nav.creatingHabit) { HabitEditor(original: nil).environmentObject(store) }
        .sheet(item: $nav.editingBlock) { BlockEditor(original: $0).environmentObject(store) }
        .sheet(isPresented: $nav.creatingBlock) { BlockEditor(original: nil).environmentObject(store) }
    }

    /// Habits still to do today, and blocks closed right now.
    private func badge(_ item: SidebarItem) -> Int {
        switch item {
        case .habits: return store.habits.filter { !store.isComplete($0) }.count
        case .blocks: return store.blocks.filter { store.state($0).isBlocking }.count
        default: return 0
        }
    }

    private func help(_ item: SidebarItem) -> String {
        let i = (SidebarItem.allCases.firstIndex(of: item) ?? 0) + 1
        let n = badge(item)
        switch item {
        case .habits where n > 0: return "⌘\(i) · \(n) \(n == 1 ? "habit" : "habits") left today"
        case .blocks where n > 0: return "⌘\(i) · \(n) \(n == 1 ? "block" : "blocks") locked"
        default: return "⌘\(i)"
        }
    }
}

/// The sidebar as a floating Liquid Glass panel, inset from the window edges, with the window buttons inside it.
struct FloatingSidebar: View {
    static let width: CGFloat = 212
    @EnvironmentObject var nav: NavState
    let badge: (SidebarItem) -> Int
    let help: (SidebarItem) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44)
            List(selection: Binding<SidebarItem?>(get: { nav.page }, set: { if let p = $0 { nav.page = p } })) {
                ForEach(SidebarItem.allCases) { item in
                    Label(item.rawValue, systemImage: item.icon)
                        .badge(badge(item))
                        .tag(item)
                        .help(help(item))
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .modifier(GlassPanel())
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }
}

/// Hide or show the sidebar (also View › Hide Sidebar, ⌃⌘S).
struct SidebarButton: View {
    @EnvironmentObject var nav: NavState
    var body: some View {
        Button { nav.sidebarHidden.toggle() } label: {
            Image(systemName: "sidebar.left").font(.system(size: 14)).frame(width: 18, height: 18)
        }
        .help(nav.sidebarHidden ? "Show Sidebar (⌃⌘S)" : "Hide Sidebar (⌃⌘S)")
        .accessibilityLabel(nav.sidebarHidden ? "Show sidebar" : "Hide sidebar")
    }
}

private struct GlassPanel: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
                    .allowsHitTesting(false))
                .compositingGroup()
                .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }
}

/// Lets the page run under the title bar; the title is drawn in the page's own title row.
private struct TransparentToolbar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.toolbar(removing: .title).toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else { content }
    }
}

// MARK: - Shared text

enum Copy {
    static func list(_ items: [String], joiner: String = "and") -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) \(joiner) \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", \(joiner) \(items.last!)"
        }
    }

    @MainActor static func progress(_ h: Habit, _ p: Double, store: AppStore) -> String {
        switch h.kind {
        case .check: return p >= 1 ? "Done today" : "Not done yet"
        case .count: return "of \(formatAmount(h.target)) \(h.unit)".trimmingCharacters(in: .whitespaces)
        case .timer: return "of \(formatAmount(h.target)) min"
        case .appUsage: return "of \(formatAmount(h.target)) min in \(list(h.trackedBundleIDs.map { store.appName($0) }, joiner: "or"))"
        case .websiteUsage: return "of \(formatAmount(h.target)) min on \(list(h.trackedDomains, joiner: "or"))"
        }
    }

    /// "Social media" reads as "social media" inside a sentence; "YouTube" or "TV" stay as typed.
    static func midSentence(_ name: String) -> String {
        guard let first = name.first, name.count > 1 else { return name }
        let second = name[name.index(after: name.startIndex)]
        return second.isUppercase ? name : first.lowercased() + name.dropFirst()
    }

    @MainActor static func state(_ b: Block, _ st: BlockState, store: AppStore) -> String {
        let needs = b.requiredHabitIDs.compactMap { store.habit($0) }.filter { !store.isComplete($0) }.map(\.name)
        let needText = b.requiredHabitIDs.isEmpty ? "No habit opens this block" :
            needs.isEmpty ? "Habits done" : "Opens after \(list(needs, joiner: b.requireAll ? "and" : "or"))"
        switch st {
        case .off: return "Turned off"
        case .vacation: return "Paused while you're on vacation"
        case .outsideSchedule: return "Off right now, outside its schedule"
        case .freeTime(let r): return "\(formatDuration(r)) of free time left today"
        case .unlockedForDay: return "Open for the rest of today"
        case .unlockedUntil(let d): return "Open until \(d.formatted(date: .omitted, time: .shortened))"
        case .locked(let a): return a > 0 ? "\(a) key\(a == 1 ? "" : "s") ready, \(b.unlockMinutes) min each" : needText
        }
    }
}

// MARK: - Today

struct TodayView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var nav: NavState
    @Environment(\.undoManager) private var undo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                VacationBanner()
                ScreenTimeAccessBanner()
                if store.habits.isEmpty && store.blocks.isEmpty {
                    Module(title: "Get started") { EmptyStart() }
                } else {
                    if !store.habits.isEmpty { habitsGroup }
                    if !store.blocks.isEmpty { blocksGroup }
                    Module(title: "Screen Time") { ScreenTimeStrip() }
                }
            }
            .pageFrame()
        }
        .navigationTitle("Today")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button { nav.newHabit() } label: { Label("New Habit", systemImage: "plus") }
                    .labelStyle(.titleAndIcon).help("New Habit (⌘N)")
            }
        }
    }

    private var left: [Habit] { store.habits.filter { !store.isComplete($0) } }

    /// The day, one plain sentence about what's left, and the gate.
    private var header: some View {
        let done = store.habits.count - left.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.ui).foregroundStyle(.secondary)
            Text(headline)
                .font(.largeTitleHG)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .padding(.bottom, 14)
                .accessibilityAddTraits(.isHeader)
            if !store.habits.isEmpty {
                GateBar()
                Text(left.isEmpty ? "All \(store.habits.count) habits done" : "\(done) of \(store.habits.count) habits done")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    .padding(.top, 4)
            }
        }
        .motion(value: left.count)
    }

    private var headline: String {
        if store.habits.isEmpty { return "Start with one habit." }
        if left.isEmpty { return "Everything's open. Nice work." }
        let words = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten"]
        func count(_ c: Int) -> String { (c < words.count ? words[c] : "\(c)") + (c == 1 ? " habit" : " habits") }
        // The locked block closest to opening: how many of its habits are still to do.
        let needs: (Block) -> Int = { b in
            let left = b.requiredHabitIDs.compactMap { store.habit($0) }.filter { !store.isComplete($0) }.count
            return b.requireAll ? left : min(left, 1)
        }
        if let b = store.blocks.filter({ store.state($0).isBlocking && needs($0) > 0 }).min(by: { needs($0) < needs($1) }) {
            return "\(count(needs(b))) until \(Copy.midSentence(b.name)) unlocks."
        }
        if Vacation.shared.active { return "Locks are paused. Enjoy the trip." }
        let n = count(left.count)
        return "\(n) left today."
    }

    private var habitsGroup: some View {
        let ids = store.habits.map(\.id)
        return RowGroup(title: "Habits") {
            ForEach(store.habits) { h in
                HabitRow(habit: h)
                    .listItem(h.id, selection: $nav.selectedHabit)
                    .reorderable(h.id, in: ids) { store.moveHabit($0, toIndex: $1, undo: undo) }
                    .contextMenu { HabitContextMenu(habit: h) }
                if h.id != ids.last { RowDivider() }
            }
        }
        // Arrow keys pick a habit; Return or Space logs it (ticks, adds a step, or starts the timer).
        .keyboardList(ids: ids, selection: $nav.selectedHabit,
                      onReturn: { id in store.habit(id).map { HabitActions.primary($0, store: store) } },
                      onSpace: { id in store.habit(id).map { HabitActions.primary($0, store: store) } })
    }

    private var blocksGroup: some View {
        let ids = store.blocks.map(\.id)
        return RowGroup(title: "Blocks") {
            ForEach(store.blocks) { b in
                BlockRow(block: b)
                    .listItem(b.id, selection: $nav.selectedBlock)
                    .contextMenu { BlockContextMenu(block: b) }
                if b.id != ids.last { RowDivider() }
            }
        }
        .keyboardList(ids: ids, selection: $nav.selectedBlock,
                      onReturn: { id in store.blocks.first { $0.id == id }.map { nav.edit($0) } },
                      onSpace: { id in
                          if let b = store.blocks.first(where: { $0.id == id }), case .locked(let a) = store.state(b), a > 0 {
                              store.spendUnlock(b)
                          }
                      },
                      autoFocus: false)
    }
}

/// Shown on Today while vacation mode has paused the locks.
struct VacationBanner: View {
    @ObservedObject private var vacation = Vacation.shared
    var body: some View {
        if let text = vacation.summary {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "airplane").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(text).font(.ui).fixedSize(horizontal: false, vertical: true)
                    if vacation.manual {
                        Button("Turn Off Vacation Mode") { vacation.manual = false }.buttonStyle(QuietButtonStyle())
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .card()
            .transition(.opacity)
        }
    }
}

/// A titled group of rows, like System Settings: heading above, rows in a white rounded box.
struct RowGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.uiStrong).padding(.horizontal, 2).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .padding(4)
                .card()
        }
    }
}

/// Hairline between rows, inset to line up with the text.
struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 50).padding(.trailing, 10)
    }
}

/// One segment per habit. Each fills as you go; when the last fills, the gaps close into one
/// green line and the gate is open.
struct GateBar: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        let allDone = !store.habits.isEmpty && store.habits.allSatisfy { store.isComplete($0) }
        HStack(spacing: allDone ? 0 : 4) {
            ForEach(store.habits) { h in
                ProgressLine(fraction: store.fraction(h), done: allDone, height: 6)
            }
        }
        .frame(height: 6)
        .motion(.spring(duration: 0.5, bounce: 0), value: allDone)
        .accessibilityElement()
        .accessibilityLabel("Habits done today")
        .accessibilityValue("\(store.habits.filter { store.isComplete($0) }.count) of \(store.habits.count)")
    }
}

/// A thin rounded progress line: accent while going, green when done, white on a highlighted row.
struct ProgressLine: View {
    let fraction: Double
    var done = false
    var height: CGFloat = 4
    @Environment(\.rowHighlighted) private var highlighted

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(highlighted ? AnyShapeStyle(Color.white.opacity(0.35)) : AnyShapeStyle(Theme.track))
                Capsule()
                    .fill(highlighted ? AnyShapeStyle(Color.white) : done ? AnyShapeStyle(Theme.done) : AnyShapeStyle(Color.accentColor))
                    .frame(width: fraction > 0 ? max(height, g.size.width * min(1, fraction)) : 0)
            }
        }
        .frame(height: height)
        .motion(.spring(duration: 0.45, bounce: 0), value: fraction)
    }
}

struct EmptyStart: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pick something you want to do before you scroll: read 10 pages, do 25 minutes of focused work, stretch. Then put your distracting apps and sites behind a block. They open once the habit is done.")
                .font(.ui).foregroundStyle(.secondary)
                .lineSpacing(2).frame(maxWidth: 520 * TextScale.value, alignment: .leading)
            Button("Add an example setup") { store.addExampleSetup() }.buttonStyle(FillButtonStyle())
        }
    }
}

// MARK: - Habit row

/// A habit as one list row: emoji, name, progress in words, a thin line, and one action.
struct HabitRow: View {
    @EnvironmentObject var store: AppStore
    let habit: Habit

    var body: some View {
        if store.runningTimerHabit == habit.id {
            // While the timer runs, redraw once a second so the seconds tick and the line keeps rising.
            TimelineView(.periodic(from: .now, by: 1)) { _ in row(live: true) }
        } else {
            row(live: false)
        }
    }

    @ViewBuilder private func row(live: Bool) -> some View {
        let p = store.progress(habit)
        let done = store.isComplete(habit)
        HStack(spacing: 12) {
            Text(habit.emoji).font(.emoji(19)).frame(width: TextScale.pt(28)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(habit.name).font(.uiStrong)
                Text(meta(p, done: done, live: live))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText(value: p))
                ProgressLine(fraction: store.fraction(habit), done: done)
                    .frame(maxWidth: TextScale.pt(240))
                    .padding(.top, 5)
            }
            Spacer(minLength: 12)
            HabitRowAction(habit: habit, done: done)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func meta(_ p: Double, done: Bool, live: Bool) -> String {
        switch habit.kind {
        case .check: return done ? "Done today" : "Once a day"
        case .count: return "\(formatAmount(p.rounded(.down))) of \(formatAmount(habit.target)) \(habit.unit)".trimmingCharacters(in: .whitespaces)
        case .timer:
            if live { let s = Int(p * 60); return String(format: "%d:%02d of %@ min, running", s / 60, s % 60, formatAmount(habit.target)) }
            return "\(formatAmount(p.rounded(.down))) of \(formatAmount(habit.target)) min"
        case .appUsage:
            return "\(formatAmount(min(p, habit.target).rounded(.down))) of \(formatAmount(habit.target)) min in \(Copy.list(habit.trackedBundleIDs.map { store.appName($0) }, joiner: "or")), from Screen Time"
        case .websiteUsage:
            return "\(formatAmount(min(p, habit.target).rounded(.down))) of \(formatAmount(habit.target)) min on \(Copy.list(habit.trackedDomains, joiner: "or")), from Screen Time"
        }
    }
}

/// The row's one action: a bordered button, or a quiet status when there's nothing to press.
struct HabitRowAction: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.rowHighlighted) private var highlighted
    let habit: Habit
    let done: Bool

    var body: some View {
        let running = store.runningTimerHabit == habit.id
        Group {
            switch habit.kind {
            case .appUsage, .websiteUsage:
                status(done ? "Done" : "Automatic", done: done)
            case .count:
                HStack(spacing: 6) {
                    if done { check }
                    Button { store.addProgress(habit.id, -HabitActions.step(habit)) } label: { Image(systemName: "minus") }
                        .buttonStyle(IconButtonStyle())
                        .disabled(store.progress(habit) <= 0)
                        .help("Remove \(formatAmount(HabitActions.step(habit)))")
                        .accessibilityLabel("Remove \(formatAmount(HabitActions.step(habit))) from \(habit.name)")
                    Button("Add \(formatAmount(HabitActions.step(habit)))") { HabitActions.primary(habit, store: store) }
                        .buttonStyle(QuietButtonStyle())
                        .help("Add \(formatAmount(HabitActions.step(habit))) (Return)")
                        .accessibilityLabel(HabitActions.primaryTitle(habit, store: store) ?? "Add")
                }
            case .timer where done:
                HStack(spacing: 6) {
                    if !running { check }
                    Button(HabitActions.primaryTitle(habit, store: store) ?? "") { HabitActions.primary(habit, store: store) }
                        .buttonStyle(QuietButtonStyle())
                }
            default:
                Button(HabitActions.primaryTitle(habit, store: store) ?? "") { HabitActions.primary(habit, store: store) }
                    .buttonStyle(QuietButtonStyle())
                    .help(habit.kind == .count ? "Add \(formatAmount(HabitActions.step(habit))) (Return). Right-click to remove." : "")
            }
        }
    }

    private var check: some View {
        Image(systemName: "checkmark").font(.callout.weight(.semibold))
            .foregroundStyle(highlighted ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.done))
            .accessibilityLabel("Done")
    }

    private func status(_ text: String, done: Bool) -> some View {
        Label { Text(text) } icon: { if done { Image(systemName: "checkmark") } }
            .labelStyle(.titleAndIcon)
            .font(.callout.weight(done ? .medium : .regular))
            .foregroundStyle(highlighted ? AnyShapeStyle(Color.white) : done ? AnyShapeStyle(Theme.done) : AnyShapeStyle(.secondary))
    }
}

/// Horizontal, compact habit line for the menu bar and lock screen.
struct HabitLine: View {
    @EnvironmentObject var store: AppStore
    let habit: Habit

    var body: some View {
        if store.runningTimerHabit == habit.id {
            TimelineView(.periodic(from: .now, by: 1)) { _ in line(live: true) }
        } else {
            line(live: false)
        }
    }

    @ViewBuilder private func line(live: Bool) -> some View {
        let p = store.progress(habit)
        let f = store.fraction(habit)
        HStack(spacing: 12) {
            Text(habit.emoji).font(.emoji(18)).frame(width: TextScale.pt(24)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(habit.name).font(.uiStrong).foregroundStyle(Theme.ink)
                    Spacer()
                    Text(habit.kind == .check ? (p >= 1 ? "Done" : "Not yet") :
                            live ? String(format: "%d:%02d of %@ min", Int(p * 60) / 60, Int(p * 60) % 60, formatAmount(habit.target)) :
                            "\(formatAmount(p.rounded(.down))) of \(formatAmount(habit.target))")
                        .font(.uiSmall).monospacedDigit().foregroundStyle(Theme.inkSoft)
                        .contentTransition(.numericText(value: p.rounded(.down)))
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track)
                        Capsule().fill(Theme.fill).frame(width: g.size.width * f)
                    }
                }
                .frame(height: 5)
                .motion(live ? .linear(duration: 1) : .spring(duration: 0.45, bounce: 0), value: f)
            }
            HabitQuickAction(habit: habit)
        }
        .accessibilityElement(children: .contain)
    }
}

struct HabitQuickAction: View {
    @EnvironmentObject var store: AppStore
    let habit: Habit
    var body: some View {
        let p = store.progress(habit)
        switch habit.kind {
        case .check:
            Button { store.setProgress(habit.id, p >= 1 ? 0 : 1) } label: {
                Image(systemName: p >= 1 ? "arrow.uturn.backward" : "checkmark")
            }
            .buttonStyle(IconButtonStyle(filled: p < 1)).help(p >= 1 ? "Undo" : "Mark done")
        case .count:
            Button { store.addProgress(habit.id, habit.target >= 20 ? 5 : 1) } label: { Image(systemName: "plus") }
                .buttonStyle(IconButtonStyle(filled: true)).help("Add progress")
        case .timer:
            let running = store.runningTimerHabit == habit.id
            Button { store.toggleTimer(habit.id) } label: { Image(systemName: running ? "pause.fill" : "play.fill") }
                .buttonStyle(IconButtonStyle(filled: !running)).help(running ? "Pause timer" : "Start timer")
        case .appUsage, .websiteUsage:
            Image(systemName: "hourglass").foregroundStyle(Theme.inkSoft).frame(width: TextScale.pt(32))
                .help("Counted from Screen Time").accessibilityLabel("Counted from Screen Time")
        }
    }
}

// MARK: - Block row

/// A block as one list row. The lock symbol and the words carry the state; colour is only a hint.
struct BlockRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.rowHighlighted) private var highlighted
    let block: Block
    var showsKeyButton = true
    /// The Blocks page shows what the block covers and an Edit button.
    var detailed = false

    var body: some View {
        let st = store.state(block)
        let locked = st.isBlocking
        HStack(spacing: 12) {
            LockBadge(locked: locked, size: 28)
                .opacity(st == .off || st == .outsideSchedule || st == .vacation ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(block.name).font(.uiStrong)
                    if block.isCommitted, let until = block.commitmentUntil {
                        Label("Locked in until \(until.formatted(date: .abbreviated, time: .omitted))", systemImage: "seal.fill")
                            .font(.uiSmall).foregroundStyle(highlighted ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.lock))
                    }
                }
                Text(status(st)).font(.callout).foregroundStyle(.secondary)
                    .contentTransition(.opacity).motion(value: status(st))
                if detailed { HStack(spacing: 8) { TargetsSummary(block: block) }.padding(.top, 3) }
            }
            Spacer(minLength: 12)
            if showsKeyButton, case .locked(let a) = st, a > 0 {
                Button("Use a key, \(block.unlockMinutes) min") { store.spendUnlock(block) }
                    .buttonStyle(KeyButtonStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else if detailed {
                Button("Edit") { NavState.shared.edit(block) }.buttonStyle(QuietButtonStyle())
            } else {
                TargetsSummary(block: block)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .motion(value: Store_stateKey(st))
        .accessibilityElement(children: .combine)
    }

    private func status(_ st: BlockState) -> String {
        let text = Copy.state(block, st, store: store)
        return st.isBlocking ? "Locked. \(text)." : text
    }
}

private func Store_stateKey(_ st: BlockState) -> String { AppStore.stateKey(st) }

/// Lock / open badge. The symbol morphs between states and bounces once when a block opens.
struct LockBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rowHighlighted) private var highlighted
    let locked: Bool
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: locked ? "lock.fill" : "lock.open.fill")
            .font(.system(size: TextScale.pt(size * 0.6), weight: .medium))
            .foregroundStyle(highlighted ? AnyShapeStyle(Color.white) : locked ? AnyShapeStyle(Theme.lock) : AnyShapeStyle(Theme.done))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : !locked)
            .frame(width: TextScale.pt(size), height: TextScale.pt(size))
            .animation(.smooth(duration: 0.3), value: locked)
            .accessibilityLabel(locked ? "Locked" : "Open")
    }
}

struct TargetsSummary: View {
    @EnvironmentObject var store: AppStore
    let block: Block
    var body: some View {
        if !block.appBundleIDs.isEmpty {
            HStack(spacing: -4) {
                ForEach(block.appBundleIDs.prefix(6), id: \.self) { id in
                    AppIcon(bundleID: id, size: 22).help(store.appName(id))
                }
            }
        }
        if !block.domains.isEmpty {
            Text(block.domains.count <= 2 ? block.domains.joined(separator: ", ") :
                    "\(block.domains[0]) and \(block.domains.count - 1) more sites")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                .help(block.domains.joined(separator: "\n"))
        }
    }
}

struct ScreenTimeStrip: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        let keys = Day.keys(last: 7)
        let totals = keys.map { k in (store.usage[k]?.totalApps ?? 0) + (k == Day.key() ? store.liveSeconds(store.frontBundle.map { [$0] } ?? []) : 0) }
        let maxT = max(totals.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.screenTimeLoaded ? formatDuration(totals.last ?? 0) : "0h 00m")
                    .font(.number(22)).monospacedDigit()
                    .redacted(reason: store.screenTimeLoaded ? [] : .placeholder)
                    .contentTransition(.numericText())
                Text("on screen today").font(.callout).foregroundStyle(.secondary)
            }
            // Bars stretch to the card's width.
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(totals.enumerated()), id: \.offset) { i, t in
                    VStack(spacing: 6) {
                        Capsule()
                            .fill(i == totals.count - 1 ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Theme.track))
                            .frame(width: TextScale.pt(20), height: store.screenTimeLoaded ? max(4, TextScale.pt(56) * t / maxT) : 4)
                            .frame(height: TextScale.pt(56), alignment: .bottom)
                        Text(Day.date(keys[i])?.formatted(.dateTime.weekday(.narrow)) ?? "")
                            .font(.uiSmall).foregroundStyle(i == totals.count - 1 ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .motion(.spring(duration: 0.45, bounce: 0), value: totals)
            .help("Last 7 days")
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Overlay (lock screen and notices)

struct OverlayView: View {
    @EnvironmentObject var model: OverlayModel
    @AppStorage(TextScale.key) private var textScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            Group {
            switch model.content {
            case .lock(let ids, let subject):
                LockView(blockIDs: ids, subject: subject,
                         onClose: { LockOverlay.shared.hide() },
                         onReturn: { LockOverlay.shared.closeAndReturn() })
                    .transition(.opacity)
            case .automation(let browser):
                NoticeView(symbol: "hand.raised.fill", tint: Theme.key, wash: Theme.keyWash,
                           title: "Allow HabitGate to see \(browser)",
                           message: "Website blocks don't work in \(browser) yet. Turn on \(browser) under HabitGate in System Settings › Privacy & Security › Automation.",
                           primary: "Open Automation settings",
                           primaryAction: {
                               NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                               LockOverlay.shared.hide()
                           },
                           secondary: "Not now")
                    .transition(.opacity)
            case .lockedIn(let until):
                NoticeView(symbol: "seal.fill", tint: Theme.lock, wash: Theme.lockWash,
                           title: "Locked in until \(until.formatted(date: .abbreviated, time: .shortened))",
                           message: "You committed to a block, so HabitGate stays open until then. That keeps the block working.",
                           primary: "OK", primaryAction: { LockOverlay.shared.hide() }, secondary: nil)
                    .transition(.opacity)
            case nil:
                EmptyView()
            }
            }
            // Grows in with the window's fade and shrinks back out along the same path.
            .scaleEffect(model.presented || reduceMotion ? 1 : 0.97)
            .animation(.spring(duration: 0.3, bounce: 0), value: model.presented)
        }
        .frame(width: 520 * TextScale.value, height: 560 * TextScale.value)
        .motion(value: model.content)
    }
}

struct NoticeView: View {
    let symbol: String
    let tint: Color
    let wash: Color
    let title: String
    let message: String
    let primary: String
    let primaryAction: () -> Void
    let secondary: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: TextScale.pt(22), weight: .semibold)).foregroundStyle(tint)
                .frame(width: TextScale.pt(48), height: TextScale.pt(48))
                .background(Circle().fill(wash))
                .accessibilityHidden(true)
            Text(title).font(.display(28)).foregroundStyle(Theme.ink).padding(.top, 20)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(message).font(.body15).foregroundStyle(Theme.inkSoft).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            Spacer(minLength: 28)
            HStack {
                if let secondary {
                    Button(secondary) { LockOverlay.shared.hide() }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button(primary, action: primaryAction)
                    .buttonStyle(FillButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct LockView: View {
    @EnvironmentObject var store: AppStore
    /// The buttons change when a block opens; their glass morphs from one set into the next.
    @Namespace private var glass
    let blockIDs: [UUID]
    let subject: String
    var onClose: () -> Void
    /// After an unlock: close and bring back the app or page.
    var onReturn: () -> Void = {}

    var body: some View {
        let blocks = store.blocks.filter { blockIDs.contains($0.id) }
        let stillLocked = blocks.contains { store.state($0).isBlocking }
        let habits = blocks.flatMap { $0.requiredHabitIDs }.reduce(into: [UUID]()) { if !$0.contains($1) { $0.append($1) } }
            .compactMap { store.habit($0) }
        let keyBlock = blocks.first { if case .locked(let a) = store.state($0) { return a > 0 }; return false }

        VStack(alignment: .leading, spacing: 0) {
            LockBadge(locked: stillLocked, size: 48)
            Text(stillLocked ? "Habits first." : "It's open.")
                .font(.display(40)).foregroundStyle(Theme.ink).padding(.top, 20)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            Text(stillLocked ? "\(subject) is behind your \(Copy.list(blocks.map(\.name))) block. \(lockReason(blocks))"
                             : "\(subject) is unlocked. Pick up where you left off.")
                .font(.body15).foregroundStyle(Theme.inkSoft).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                .contentTransition(.opacity)

            if !habits.isEmpty && stillLocked {
                VStack(spacing: 16) {
                    ForEach(habits) { HabitLine(habit: $0) }
                }
                .padding(.top, 28)
                .transition(.opacity)
            }

            Spacer(minLength: 28)
            HStack {
                if stillLocked, let b = keyBlock {
                    // A key is ready: spending it is the main action (Return); Esc goes back.
                    Button("Back to work") { onClose() }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                        .glassMorph("secondary", in: glass)
                    Spacer()
                    Button("Use a key for \(b.unlockMinutes) min") { store.spendUnlock(b) }
                        .buttonStyle(KeyButtonStyle()).keyboardShortcut(.defaultAction)
                        .glassMorph("primary", in: glass)
                } else if stillLocked {
                    Spacer()
                    Button("Back to work") { onClose() }
                        .buttonStyle(FillButtonStyle()).keyboardShortcut(.defaultAction)
                        .glassMorph("primary", in: glass)
                } else {
                    Button("Close") { onClose() }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                        .glassMorph("secondary", in: glass)
                    Spacer()
                    Button("Go to \(subject)") { onReturn() }
                        .buttonStyle(FillButtonStyle()).keyboardShortcut(.defaultAction)
                        .glassMorph("primary", in: glass)
                }
            }
            .glassGroup(spacing: 12)
            // Esc always closes the overlay, whichever buttons are showing.
            .background {
                if stillLocked && keyBlock == nil {
                    Button("Close", action: onClose).keyboardShortcut(.cancelAction)
                        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .motion(value: stillLocked)
    }

    func lockReason(_ blocks: [Block]) -> String {
        guard let b = blocks.first else { return "" }
        if b.requiredHabitIDs.isEmpty { return "Nothing unlocks it while it's active." }
        return b.requireAll ? "Finish these to open it." : "Finish any one of these to open it."
    }
}

// MARK: - Menu bar

struct MenuBarView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openWindow) private var openWindow
    @AppStorage(TextScale.key) private var textScale = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(store.habits.allSatisfy { store.isComplete($0) } ? "Habits done" :
                        "\(store.habits.filter { !store.isComplete($0) }.count) habits to go")
                    .font(.display(20)).foregroundStyle(Theme.ink)
                Spacer()
                Text(formatDuration(store.usage[Day.key()]?.totalApps ?? 0) + " today")
                    .font(.uiSmall).monospacedDigit().foregroundStyle(Theme.inkSoft)
            }
            ForEach(store.habits) { h in HabitLine(habit: h).contextMenu { HabitContextMenu(habit: h) } }
            if let note = Vacation.shared.summary {
                Label(note, systemImage: "airplane").font(.uiSmall).foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !store.blocks.isEmpty {
                Divider()
                ForEach(store.blocks) { b in
                    let st = store.state(b)
                    HStack(spacing: 10) {
                        LockBadge(locked: st.isBlocking, size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.name).font(.uiStrong).foregroundStyle(Theme.ink)
                            Text(Copy.state(b, st, store: store)).font(.uiSmall).foregroundStyle(Theme.inkSoft).lineLimit(1)
                        }
                        Spacer()
                        if case .locked(let a) = st, a > 0 {
                            Button("Use key") { store.spendUnlock(b) }.buttonStyle(KeyButtonStyle())
                        } else if case .unlockedUntil(let d) = st {
                            Text(d, style: .timer).font(.uiSmall.monospacedDigit()).foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button("Open HabitGate") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                .buttonStyle(QuietButtonStyle())
                SettingsLink { Text("Settings…") }
                    .buttonStyle(QuietButtonStyle())
                    .simultaneousGesture(TapGesture().onEnded { NSApp.activate() })
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(QuietButtonStyle())
                    .disabled(store.anyCommitted)
                    .help(store.anyCommitted ? "A locked-in block keeps HabitGate open" : "Quit HabitGate")
            }
            if store.anyCommitted, let until = store.blocks.compactMap({ $0.isCommitted ? $0.commitmentUntil : nil }).max() {
                Text("Quit is off while a block is locked in, until \(until.formatted(date: .abbreviated, time: .shortened)).")
                    .font(.uiSmall).foregroundStyle(Theme.inkSoft)
            }
        }
        .padding(18)
        .frame(width: 340 * TextScale.value)
        // No fill of its own: the menu bar panel's system material shows through, like every other menu bar extra.
    }
}
