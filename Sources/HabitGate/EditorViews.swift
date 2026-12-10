import SwiftUI

// MARK: - Habits list + heatmap

struct HabitsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var nav: NavState
    @Environment(\.undoManager) private var undo

    var body: some View {
        let ids = store.habits.map(\.id)
        Page(title: "Habits", subtitle: "Each square is one day. The darker it is, the more of the goal you reached. Drag to reorder.") {
            Button { nav.newHabit() } label: { Label("New Habit", systemImage: "plus") }
                .labelStyle(.titleAndIcon).help("Add a habit (⌘N)")
        } content: {
            if store.habits.isEmpty { Module(title: "Get started", symbol: "sparkles") { EmptyStart() } }
            VStack(spacing: 16) {
                ForEach(store.habits) { h in
                    HabitHistoryRow(habit: h, onEdit: { nav.edit(h) })
                        .listItem(h.id, selection: $nav.selectedHabit, cornerRadius: 10, style: .ring)
                        .reorderable(h.id, in: ids) { store.moveHabit($0, toIndex: $1, undo: undo) }
                        .contextMenu { HabitContextMenu(habit: h) }
                }
            }
            .keyboardList(ids: ids, selection: $nav.selectedHabit,
                          onReturn: { id in store.habit(id).map { nav.edit($0) } },
                          onSpace: { id in store.habit(id).map { HabitActions.primary($0, store: store) } },
                          onDelete: { id in
                              if let h = store.habit(id) { withAnimation(.smooth(duration: 0.25)) { store.delete(h, undo: undo) } }
                          })
        }
    }
}

struct HabitHistoryRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.undoManager) private var undo
    let habit: Habit
    var onEdit: () -> Void

    var body: some View {
        let streak = Heatmap.streak(habit, store: store)
        Module(title: "\(habit.emoji)  \(habit.name)", symbol: nil,
               trailing: "\(streak) \(streak == 1 ? "day" : "days") in a row") {
            Text(goalText).font(.ui).foregroundStyle(.secondary)
            Heatmap(habit: habit)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                Button("Edit", action: onEdit).buttonStyle(QuietButtonStyle())
                Button("Delete") { withAnimation(.smooth(duration: 0.25)) { store.delete(habit, undo: undo) } }
                    .buttonStyle(QuietButtonStyle())
                    .help("Delete this habit. Edit › Undo (⌘Z) brings it back with its history.")
                    .disabled(store.isHabitLocked(habit))
                }
                .glassGroup()
                if store.isHabitLocked(habit) {
                    Label("A locked-in block depends on this habit", systemImage: "seal.fill")
                        .font(.uiSmall).foregroundStyle(Theme.lock)
                }
            }
        }
    }

    var goalText: String {
        switch habit.kind {
        case .check: return "Once a day"
        case .count: return "\(formatAmount(habit.target)) \(habit.unit) a day"
        case .timer: return "\(formatAmount(habit.target)) minutes of focus a day"
        case .appUsage: return "\(formatAmount(habit.target)) minutes a day in \(Copy.list(habit.trackedBundleIDs.map { store.appName($0) }, joiner: "or"))"
        case .websiteUsage: return "\(formatAmount(habit.target)) minutes a day on \(Copy.list(habit.trackedDomains, joiner: "or"))"
        }
    }
}

struct Heatmap: View {
    @EnvironmentObject var store: AppStore
    let habit: Habit
    @State private var width: CGFloat = 0

    /// As many weeks as fit the card (up to a year), so the heatmap never forces the window wider.
    private var weeks: Int {
        let step = TextScale.pt(13) + 3
        return max(4, min(52, Int((width - 4 + 3) / step)))
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { g in
                Color.clear.onAppear { width = g.size.width }
                    .onChange(of: g.size.width) { _, w in width = w }
            })
    }

    @ViewBuilder private var content: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekday = cal.component(.weekday, from: today) - 1 // 0 = Sunday
        let start = cal.date(byAdding: .day, value: -(weeks - 1) * 7 - weekday, to: today)!
        let dates = (0..<(weeks * 7)).map { cal.date(byAdding: .day, value: $0, to: start)! }
        let values = dates.map { $0 > today ? -1 : store.fraction(habit, day: Day.key($0)) }
        HeatmapCanvas(dates: dates, values: values, todayIndex: dates.firstIndex { cal.isDate($0, inSameDayAs: today) } ?? -1,
                      weeks: weeks)
            .equatable()
    }

    @MainActor static func streak(_ habit: Habit, store: AppStore) -> Int {
        let cal = Calendar.current
        var d = cal.startOfDay(for: Date())
        if !store.isComplete(habit, day: Day.key(d)) { d = cal.date(byAdding: .day, value: -1, to: d)! }
        var n = 0
        while store.isComplete(habit, day: Day.key(d)) && n < 3650 {
            n += 1; d = cal.date(byAdding: .day, value: -1, to: d)!
        }
        return n
    }
}

/// Draws the whole year in one Canvas (instead of ~360 views each with a tooltip) and shows the
/// hovered day in a caption, which is far easier to read than 13 pt tooltips.
struct HeatmapCanvas: View, Equatable {
    let dates: [Date]
    let values: [Double]
    let todayIndex: Int
    let weeks: Int
    @State private var hovered: Int?

    static func == (a: HeatmapCanvas, b: HeatmapCanvas) -> Bool {
        a.values == b.values && a.todayIndex == b.todayIndex && a.weeks == b.weeks
    }

    var body: some View {
        let cell = TextScale.pt(13), gap: CGFloat = 3, step = cell + gap
        VStack(alignment: .leading, spacing: 8) {
            Canvas { ctx, _ in
                for i in values.indices {
                    let v = values[i]
                    guard v >= 0 else { continue }
                    let rect = CGRect(x: 2 + CGFloat(i / 7) * step, y: 2 + CGFloat(i % 7) * step, width: cell, height: cell)
                    let path = Path(roundedRect: rect, cornerRadius: 3)
                    ctx.fill(path, with: .color(v == 0 ? Theme.track : Color.accentColor.opacity(0.3 + 0.7 * v)))
                    if i == todayIndex || i == hovered {
                        ctx.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 4),
                                   with: .color(Theme.ink), lineWidth: 1.5)
                    }
                }
            }
            .frame(width: CGFloat(weeks) * step - gap + 4, height: 7 * step - gap + 4)
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    let i = Int((p.x - 2) / step) * 7 + Int((p.y - 2) / step)
                    hovered = values.indices.contains(i) && values[i] >= 0 ? i : nil
                case .ended: hovered = nil
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Last \(weeks) weeks")
            .accessibilityValue("\(values.filter { $0 >= 1 }.count) days at goal")

            Text(caption).font(.uiSmall).monospacedDigit().foregroundStyle(Theme.inkSoft)
        }
    }

    var caption: String {
        guard let i = hovered else { return "Last \(weeks) weeks. Point at a day to see it." }
        let pct = Int(max(0, values[i]) * 100)
        return "\(dates[i].formatted(.dateTime.weekday(.wide).day().month(.wide))): \(pct == 0 ? "nothing logged" : "\(pct)% of goal")"
    }
}

struct HabitEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let original: Habit?
    @State private var h: Habit
    @State private var domainText = ""
    @State private var pickingApp = false

    init(original: Habit?) {
        self.original = original
        _h = State(initialValue: original ?? Habit(name: "", emoji: "📚", kind: .count, target: 10, unit: "pages"))
    }

    var locked: Bool { original.map { store.isHabitLocked($0) } ?? false }
    var minTarget: Double { locked ? (original?.target ?? 1) : 1 }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if locked {
                    Text("A committed block depends on this habit, so its goal can only go up.")
                        .foregroundStyle(.purple)
                }
                Section("Habit") {
                    HStack {
                        TextField("Emoji", text: $h.emoji).frame(width: 60)
                        TextField("Name", text: $h.name)
                    }
                    Picker("Type", selection: $h.kind) {
                        ForEach(HabitKind.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                    .disabled(locked)
                    if h.kind != .check {
                        HStack {
                            Text(h.kind.isMinutes ? "Goal (minutes per day)" : "Goal per day")
                            Spacer()
                            TextField("", value: $h.target, format: .number).frame(width: 70).multilineTextAlignment(.trailing)
                            Stepper("", value: $h.target, in: minTarget...10000, step: 1).labelsHidden()
                        }
                    }
                    if h.kind == .count {
                        TextField("Unit (pages, cards, reps…)", text: $h.unit)
                    }
                }
                if h.kind == .appUsage {
                    Section("Counts time spent in") {
                        ForEach(h.trackedBundleIDs, id: \.self) { id in
                            HStack {
                                Image(nsImage: AppCatalog.icon(id)).resizable().frame(width: 20, height: 20)
                                Text(store.appName(id))
                                Spacer()
                                Button(role: .destructive) { h.trackedBundleIDs.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless).disabled(locked)
                            }
                        }
                        Button("Add app…") { pickingApp = true }
                    }
                }
                if h.kind == .websiteUsage {
                    Section("Counts time spent on (macOS Screen Time records Safari and Safari web apps)") {
                        ForEach(h.trackedDomains, id: \.self) { d in
                            HStack {
                                Text(d)
                                Spacer()
                                Button(role: .destructive) { h.trackedDomains.removeAll { $0 == d } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless).disabled(locked)
                            }
                        }
                        HStack {
                            TextField("e.g. duolingo.com", text: $domainText).onSubmit(addDomain)
                            Button("Add", action: addDomain)
                        }
                    }
                }
                Section("Shortcuts & automation") {
                    Text("Log progress from Shortcuts, Raycast, scripts or other apps:\nopen \"habitgate://log?habit=\(h.name.isEmpty ? "Read" : h.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? h.name)&amount=5\"")
                        .font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    if h.kind == .check { h.target = 1 }
                    h.target = max(h.target, minTarget)
                    withAnimation(.smooth(duration: 0.3)) { store.upsert(h) }; dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(h.name.trimmingCharacters(in: .whitespaces).isEmpty ||
                          (h.kind == .appUsage && h.trackedBundleIDs.isEmpty) ||
                          (h.kind == .websiteUsage && h.trackedDomains.isEmpty))
            }
            .padding()
        }
        .frame(minWidth: 480, idealWidth: 540, maxWidth: .infinity, minHeight: 440, idealHeight: 600, maxHeight: .infinity)
        .sheet(isPresented: $pickingApp) {
            AppPicker(exclude: Set(h.trackedBundleIDs)) { h.trackedBundleIDs.append($0) }
        }
    }

    func addDomain() {
        let d = Domain.normalize(domainText)
        if !d.isEmpty, !h.trackedDomains.contains(d) { h.trackedDomains.append(d) }
        domainText = ""
    }
}

// MARK: - Blocks

struct BlocksView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var nav: NavState
    @Environment(\.undoManager) private var undo

    var body: some View {
        let ids = store.blocks.map(\.id)
        Page(title: "Blocks", subtitle: "Apps and sites stay closed until the habits you pick are done. Drag to reorder.") {
            Button { nav.newBlock() } label: { Label("New Block", systemImage: "plus") }
                .labelStyle(.titleAndIcon).help("Add a block (⇧⌘N)")
        } content: {
            if store.blocks.isEmpty {
                Text("No blocks yet. Make one for the apps and sites you reach for first.")
                    .font(.body15).foregroundStyle(.secondary)
            }
            if !store.blocks.isEmpty { BlockList()
            .keyboardList(ids: ids, selection: $nav.selectedBlock,
                          onReturn: { id in store.blocks.first { $0.id == id }.map { nav.edit($0) } },
                          onSpace: { id in
                              if let b = store.blocks.first(where: { $0.id == id }), case .locked(let a) = store.state(b), a > 0 {
                                  store.spendUnlock(b)
                              }
                          },
                          onDelete: { id in
                              if let b = store.blocks.first(where: { $0.id == id }) {
                                  withAnimation(.smooth(duration: 0.25)) { store.delete(b, undo: undo) }
                              }
                          })
            }
        }
    }
}

/// The Blocks page list: one grouped box of block rows, each with Edit.
struct BlockList: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var nav: NavState
    @Environment(\.undoManager) private var undo

    var body: some View {
        let ids = store.blocks.map(\.id)
        VStack(spacing: 0) {
            ForEach(store.blocks) { b in
                row(b, ids: ids)
                if b.id != ids.last { RowDivider() }
            }
        }
        .padding(4)
        .card()
    }

    private func row(_ b: Block, ids: [UUID]) -> some View {
        BlockRow(block: b, detailed: true)
            .listItem(b.id, selection: $nav.selectedBlock)
            .reorderable(b.id, in: ids) { store.moveBlock($0, toIndex: $1, undo: undo) }
            .contextMenu { BlockContextMenu(block: b) }
    }
}

struct BlockEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let original: Block?
    @State private var b: Block
    @State private var domainText = ""
    @State private var allowText = ""
    @State private var pickingApp = false
    @State private var commitChoice: Int?
    @State private var confirmCommit = false

    init(original: Block?) {
        self.original = original
        _b = State(initialValue: original ?? Block(name: "Distractions"))
    }

    var committed: Bool { original?.isCommitted ?? false }
    func wasOriginalApp(_ id: String) -> Bool { committed && (original?.appBundleIDs.contains(id) ?? false) }
    func wasOriginalDomain(_ d: String) -> Bool { committed && (original?.domains.contains(d) ?? false) }

    static let presets = ["youtube.com", "reddit.com", "x.com", "instagram.com", "tiktok.com", "facebook.com", "netflix.com", "twitch.tv", "news.ycombinator.com"]
    static let commitOptions: [(String, Int)] = [("1 day", 1), ("1 week", 7), ("1 month", 30), ("1 year", 365)]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if committed, let until = original?.commitmentUntil {
                    Label("Locked in until \(until.formatted(date: .abbreviated, time: .shortened)). You can add apps and sites or make it stricter, but you can't loosen it.",
                          systemImage: "seal.fill").foregroundStyle(.purple)
                }
                Section {
                    TextField("Name", text: $b.name)
                    Toggle("Enabled", isOn: $b.isEnabled).disabled(committed)
                }
                Section("Blocked apps") {
                    ForEach(b.appBundleIDs, id: \.self) { id in
                        HStack {
                            Image(nsImage: AppCatalog.icon(id)).resizable().frame(width: 20, height: 20)
                            Text(store.appName(id))
                            Spacer()
                            if !wasOriginalApp(id) {
                                Button(role: .destructive) { b.appBundleIDs.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    Button("Add app…") { pickingApp = true }
                }
                Section("Blocked websites") {
                    ForEach(b.domains, id: \.self) { d in
                        HStack {
                            Image(systemName: "globe")
                            Text(d)
                            Spacer()
                            if !wasOriginalDomain(d) {
                                Button(role: .destructive) { b.domains.removeAll { $0 == d } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    HStack {
                        TextField("Add a site, e.g. youtube.com", text: $domainText).onSubmit(addDomain)
                        Button("Add", action: addDomain)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Self.presets.filter { !b.domains.contains($0) }, id: \.self) { p in
                                Button("+ \(p)") { b.domains.append(p) }.controlSize(.small)
                            }
                        }
                    }
                }
                Section {
                    ForEach(b.allowedDomains, id: \.self) { d in
                        HStack {
                            Image(systemName: "checkmark.shield").foregroundStyle(Color.accentColor)
                            Text(d)
                            Spacer()
                            Button(role: .destructive) { b.allowedDomains.removeAll { $0 == d } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    if !committed {
                        HStack {
                            TextField("e.g. music.youtube.com", text: $allowText).onSubmit(addAllowed)
                            Button("Add", action: addAllowed)
                        }
                    }
                } header: {
                    Text("Always allow")
                } footer: {
                    Text(committed ? "Locked in: exceptions can be removed but not added." :
                            "These stay open even when a blocked site covers them, e.g. allow music.youtube.com while youtube.com is blocked. This also applies to Safari web apps like YT Music.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Unlock by doing") {
                    if store.habits.isEmpty { Text("Create habits first, or leave empty to keep this block always locked.").foregroundStyle(.secondary) }
                    ForEach(store.habits) { h in
                        Toggle("\(h.emoji) \(h.name)  ·  \(formatAmount(h.target)) \(h.unitLabel)", isOn: Binding(
                            get: { b.requiredHabitIDs.contains(h.id) },
                            set: { on in if on { b.requiredHabitIDs.append(h.id) } else { b.requiredHabitIDs.removeAll { $0 == h.id } } }
                        ))
                        .disabled(committed)
                    }
                    if b.requiredHabitIDs.count > 1 {
                        Picker("Require", selection: $b.requireAll) {
                            Text("All of them").tag(true)
                            Text("Any one").tag(false)
                        }
                        .pickerStyle(.segmented).disabled(committed)
                    }
                    Picker("When done", selection: $b.unlockMode) {
                        ForEach(UnlockMode.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(committed)
                    if b.unlockMode == .timed {
                        Stepper("Each unlock lasts \(b.unlockMinutes) min", value: $b.unlockMinutes,
                                in: 1...(committed ? (original?.unlockMinutes ?? 240) : 240), step: 5)
                        Text("Every time you hit a habit goal again (e.g. 2× the pages), you bank another unlock.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("App limit") {
                    Stepper(b.freeMinutesPerDay == 0 ? "No free time — locked immediately" : "Allow \(b.freeMinutesPerDay) free min/day before locking",
                            value: $b.freeMinutesPerDay, in: 0...(committed ? (original?.freeMinutesPerDay ?? 0) : 600), step: 5)
                }
                Section("Schedule") {
                    Toggle("Only active on a schedule", isOn: $b.scheduleEnabled).disabled(committed)
                    if b.scheduleEnabled {
                        HStack {
                            ForEach(1...7, id: \.self) { d in
                                let sym = Calendar.current.veryShortWeekdaySymbols[d - 1]
                                Toggle(sym, isOn: Binding(
                                    get: { b.days.contains(d) },
                                    set: { on in if on { b.days.insert(d) } else { b.days.remove(d) } }))
                                .toggleStyle(.button)
                            }
                        }
                        .disabled(committed)
                        DatePicker("From", selection: minuteBinding(\.startMinute), displayedComponents: .hourAndMinute).disabled(committed)
                        DatePicker("Until", selection: minuteBinding(\.endMinute), displayedComponents: .hourAndMinute).disabled(committed)
                    }
                }
                Section("Lock in (no early exit)") {
                    Text("While locked in, you can't delete this block, remove apps or sites, lower habit goals, turn it off, or quit HabitGate. There is no password to undo it.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        ForEach(Self.commitOptions, id: \.1) { opt in
                            Button("Lock for \(opt.0)") { commitChoice = opt.1; confirmCommit = true }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { withAnimation(.smooth(duration: 0.3)) { store.upsert(b) }; dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(b.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(minWidth: 540, idealWidth: 620, maxWidth: .infinity, minHeight: 520, idealHeight: 760, maxHeight: .infinity)
        .sheet(isPresented: $pickingApp) {
            AppPicker(exclude: Set(b.appBundleIDs)) { b.appBundleIDs.append($0) }
        }
        .alert("Lock this block?", isPresented: $confirmCommit) {
            Button("Lock it in", role: .destructive) {
                guard let days = commitChoice else { return }
                let base = max(Date(), b.commitmentUntil ?? Date())
                b.commitmentUntil = Calendar.current.date(byAdding: .day, value: days, to: base)
                b.isEnabled = true
                store.upsert(b)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone until the lock ends.")
        }
    }

    func addDomain() {
        let d = Domain.normalize(domainText)
        if !d.isEmpty, !b.domains.contains(d) { b.domains.append(d) }
        domainText = ""
    }

    func addAllowed() {
        let d = Domain.normalize(allowText)
        if !d.isEmpty, !b.allowedDomains.contains(d) { b.allowedDomains.append(d) }
        allowText = ""
    }

    func minuteBinding(_ kp: WritableKeyPath<Block, Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(b[keyPath: kp] * 60)) },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                b[keyPath: kp] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}

// MARK: - App picker

struct AppPicker: View {
    @Environment(\.dismiss) private var dismiss
    let exclude: Set<String>
    let onPick: (String) -> Void
    @State private var query = ""
    @State private var apps: [AppCatalog.Entry] = []
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search apps", text: $query).textFieldStyle(.roundedBorder).padding()
            List(apps.filter { !exclude.contains($0.bundleID) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }) { app in
                Button {
                    AppStore.shared.appNames[app.bundleID] = app.name
                    onPick(app.bundleID); dismiss()
                } label: {
                    HStack {
                        Image(nsImage: AppCatalog.icon(app.bundleID)).resizable().frame(width: 24, height: 24)
                        Text(app.name)
                        Spacer()
                        Text(app.bundleID).font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }.padding()
        }
        .frame(minWidth: 420, idealWidth: 460, maxWidth: .infinity, minHeight: 400, idealHeight: 520, maxHeight: .infinity)
        .overlay {
            if !loaded {
                ProgressView("Finding apps…").controlSize(.small).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .task {
            // Scanning ~100 app bundles takes ~75 ms: do it off the main thread so the sheet opens smoothly.
            let found = await Task.detached(priority: .userInitiated) { AppCatalog.installed() }.value
            withAnimation(.smooth(duration: 0.2)) { apps = found; loaded = true }
        }
    }
}
