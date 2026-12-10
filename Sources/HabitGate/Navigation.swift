import SwiftUI
import AppKit

// MARK: - Navigation state shared by the window, the menus and the menu bar panel

enum SidebarItem: String, CaseIterable, Identifiable {
    case today = "Today", habits = "Habits", blocks = "Blocks", screenTime = "Screen Time"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .today: return "sun.horizon"
        case .habits: return "chart.bar.fill"
        case .blocks: return "lock"
        case .screenTime: return "hourglass"
        }
    }
}

/// Which page is showing, what is selected, and which editor is open. Menus read and drive it too,
/// so File › New Habit or a right-click › Edit works from anywhere.
@MainActor
final class NavState: ObservableObject {
    static let shared = NavState()

    @Published var page: SidebarItem = .today
    /// The habit or block the keyboard and the Habit / Block menus act on.
    @Published var selectedHabit: UUID?
    @Published var selectedBlock: UUID?

    @Published var editingHabit: Habit?
    @Published var editingBlock: Block?
    @Published var creatingHabit = false
    @Published var creatingBlock = false

    @AppStorage("sidebarHidden") var sidebarHidden = false {
        willSet { objectWillChange.send() }
    }

    /// Opens the main window if it was closed (HabitGate keeps running in the menu bar).
    func showWindow() {
        DockPresence.openMain?()
        NSApp.activate()
    }

    func newHabit() { showWindow(); page = .habits; creatingHabit = true }
    func newBlock() { showWindow(); page = .blocks; creatingBlock = true }
    func edit(_ h: Habit) { showWindow(); editingHabit = h }
    func edit(_ b: Block) { showWindow(); editingBlock = b }

    var anyEditorOpen: Bool { editingHabit != nil || editingBlock != nil || creatingHabit || creatingBlock }
}

// MARK: - Actions on a habit, shared by right-click menus, the Habit menu and the keyboard

@MainActor
enum HabitActions {
    /// What Return / Space / ⌘↩ does: tick a yes/no habit, add one step, or start/stop the timer.
    static func primary(_ h: Habit, store: AppStore) {
        let p = store.progress(h)
        switch h.kind {
        case .check: store.setProgress(h.id, p >= 1 ? 0 : 1)
        case .count: store.addProgress(h.id, step(h))
        case .timer: store.toggleTimer(h.id)
        case .appUsage, .websiteUsage: break
        }
    }

    static func primaryTitle(_ h: Habit, store: AppStore) -> String? {
        switch h.kind {
        case .check: return store.progress(h) >= 1 ? "Mark Not Done" : "Mark Done"
        case .count: return "Add \(formatAmount(step(h))) to \(h.name)"
        case .timer: return store.runningTimerHabit == h.id ? "Pause Timer" : "Start Timer"
        case .appUsage, .websiteUsage: return nil
        }
    }

    static func step(_ h: Habit) -> Double { h.target >= 20 ? 5 : 1 }

    static func canReset(_ h: Habit, store: AppStore) -> Bool {
        h.kind != .appUsage && h.kind != .websiteUsage && store.progress(h) > 0
    }

    static func reset(_ h: Habit, store: AppStore) {
        if store.runningTimerHabit == h.id { store.commitTimer() }
        store.setProgress(h.id, 0)
    }
}

/// The right-click menu for a habit, wherever it appears.
struct HabitContextMenu: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.undoManager) private var undo
    let habit: Habit

    var body: some View {
        if let title = HabitActions.primaryTitle(habit, store: store) {
            Button(title) { HabitActions.primary(habit, store: store) }
        }
        if habit.kind == .count {
            Button("Remove \(formatAmount(HabitActions.step(habit)))") {
                store.addProgress(habit.id, -HabitActions.step(habit))
            }
            .disabled(store.progress(habit) <= 0)
        }
        if HabitActions.canReset(habit, store: store) {
            Button("Reset Today") { HabitActions.reset(habit, store: store) }
        }
        Divider()
        Button("Edit Habit…") { NavState.shared.edit(habit) }
        Button("Show History") { NavState.shared.showWindow(); NavState.shared.page = .habits; NavState.shared.selectedHabit = habit.id }
        Divider()
        Button("Move Up") { store.moveHabit(habit.id, by: -1, undo: undo) }.disabled(store.habits.first?.id == habit.id)
        Button("Move Down") { store.moveHabit(habit.id, by: 1, undo: undo) }.disabled(store.habits.last?.id == habit.id)
        Divider()
        Button("Delete Habit", role: .destructive) { withAnimation(.smooth(duration: 0.25)) { store.delete(habit, undo: undo) } }
            .disabled(store.isHabitLocked(habit))
    }
}

/// The right-click menu for a block.
struct BlockContextMenu: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.undoManager) private var undo
    let block: Block

    var body: some View {
        if case .locked(let a) = store.state(block), a > 0 {
            Button("Use a Key (\(block.unlockMinutes) min)") { store.spendUnlock(block) }
            Divider()
        }
        Button("Edit Block…") { NavState.shared.edit(block) }
        Divider()
        Button("Move Up") { store.moveBlock(block.id, by: -1, undo: undo) }.disabled(store.blocks.first?.id == block.id)
        Button("Move Down") { store.moveBlock(block.id, by: 1, undo: undo) }.disabled(store.blocks.last?.id == block.id)
        Divider()
        Button("Delete Block", role: .destructive) { withAnimation(.smooth(duration: 0.25)) { store.delete(block, undo: undo) } }
            .disabled(block.isCommitted)
    }
}

// MARK: - Menu bar commands

struct HabitGateCommands: Commands {
    @ObservedObject var nav: NavState
    @ObservedObject var store: AppStore
    private var undo: UndoManager? { NSApp.keyWindow?.undoManager }
    private var habit: Habit? { nav.selectedHabit.flatMap { store.habit($0) } }
    private var block: Block? { nav.selectedBlock.flatMap { id in store.blocks.first { $0.id == id } } }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Habit…") { nav.newHabit() }.keyboardShortcut("n")
            Button("New Block…") { nav.newBlock() }.keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .sidebar) {
            ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { i, item in
                Toggle(item.rawValue, isOn: Binding(get: { nav.page == item },
                                                    set: { _ in nav.showWindow(); nav.page = item }))
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Button(nav.sidebarHidden ? "Show Sidebar" : "Hide Sidebar") {
                withAnimation(.spring(duration: 0.35, bounce: 0)) { nav.sidebarHidden.toggle() }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
        }

        CommandMenu("Habit") {
            Button(habit.flatMap { HabitActions.primaryTitle($0, store: store) } ?? "Log Progress") {
                if let habit { HabitActions.primary(habit, store: store) }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(habit.flatMap { HabitActions.primaryTitle($0, store: store) } == nil)
            Button("Reset Today") { if let habit { HabitActions.reset(habit, store: store) } }
                .disabled(!(habit.map { HabitActions.canReset($0, store: store) } ?? false))
            Divider()
            Button("Edit Habit…") { if let habit { nav.edit(habit) } }
                .keyboardShortcut("e")
                .disabled(habit == nil)
            Button("Move Up") { if let habit { store.moveHabit(habit.id, by: -1, undo: undo) } }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(habit == nil || store.habits.first?.id == habit?.id)
            Button("Move Down") { if let habit { store.moveHabit(habit.id, by: 1, undo: undo) } }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(habit == nil || store.habits.last?.id == habit?.id)
            Divider()
            Button("Delete Habit") { if let habit { store.delete(habit, undo: undo) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(habit == nil || habit.map { store.isHabitLocked($0) } == true)
        }

        CommandMenu("Block") {
            Button("Use a Key") { if let block { store.spendUnlock(block) } }
                .keyboardShortcut("k")
                .disabled({ if let block, case .locked(let a) = store.state(block), a > 0 { return false }; return true }())
            Divider()
            Button("Edit Block…") { if let block { nav.edit(block) } }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(block == nil)
            Button("Delete Block") { if let block { store.delete(block, undo: undo) } }
                .disabled(block == nil || block?.isCommitted == true)
        }
    }
}

// MARK: - Keyboard-navigable collections

/// Lets the items inside a `keyboardList` draw their selection and grab focus when clicked.
struct ListContext {
    var hasFocus = false
    var focus: () -> Void = {}
}

private struct ListContextKey: EnvironmentKey { static let defaultValue = ListContext() }
extension EnvironmentValues {
    var listContext: ListContext {
        get { self[ListContextKey.self] }
        set { self[ListContextKey.self] = newValue }
    }
}

/// Makes a stack or grid of items behave like a Mac list: click or arrow keys to select,
/// Return and Space to act, Delete to remove (with ⌘Z to bring it back).
private struct KeyboardList: ViewModifier {
    let ids: [UUID]
    @Binding var selection: UUID?
    var onReturn: (UUID) -> Void
    var onSpace: (UUID) -> Void
    var onDelete: ((UUID) -> Void)?
    var autoFocus = true
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            // Keyboard focus only. The default also treats a click on the list as "activate", which
            // swallowed button clicks and ran the selected row's action instead of the clicked button's.
            .focusable(interactions: .edit)
            .focused($focused)
            .focusEffectDisabled()
            .environment(\.listContext, ListContext(hasFocus: focused, focus: { focused = true }))
            .onMoveCommand { dir in
                guard !ids.isEmpty else { return }
                let i = selection.flatMap { ids.firstIndex(of: $0) }
                switch dir {
                case .up, .left: selection = ids[max(0, (i ?? ids.count) - 1)]
                case .down, .right: selection = ids[min(ids.count - 1, (i ?? -1) + 1)]
                @unknown default: break
                }
            }
            .onKeyPress(.return) { act(onReturn) }
            .onKeyPress(.space) { act(onSpace) }
            .onDeleteCommand { if let id = selection, ids.contains(id) { onDelete?(id) } }
            // Each page has one list; give it the keyboard as the page appears so arrows work at once.
            .task { if autoFocus { focused = true } }
            .onChange(of: focused) { _, f in
                // Tabbing in selects the first item, so there's always something to act on.
                if f, selection.map({ !ids.contains($0) }) ?? true { selection = ids.first }
            }
    }

    private func act(_ f: (UUID) -> Void) -> KeyPress.Result {
        guard let id = selection, ids.contains(id) else { return .ignored }
        f(id)
        return .handled
    }
}

/// True for the row that is selected in a focused list, so it can draw its contents in white.
private struct RowHighlightedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var rowHighlighted: Bool {
        get { self[RowHighlightedKey.self] }
        set { self[RowHighlightedKey.self] = newValue }
    }
}

enum ListItemStyle { case fill, ring }

/// Marks one item of a `keyboardList` and selects it on click.
/// Rows (`.fill`) fill with the accent colour like any Mac list, grey when the list isn't focused;
/// large cards (`.ring`) get a focus ring instead.
private struct ListItem: ViewModifier {
    let id: UUID
    @Binding var selection: UUID?
    var cornerRadius: CGFloat
    var style: ListItemStyle
    @Environment(\.listContext) private var list
    @State private var hovering = false

    func body(content: Content) -> some View {
        let selected = selection == id
        let highlighted = selected && list.hasFocus
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            switch style {
            case .fill:
                content
                    .foregroundStyle(highlighted ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                    .environment(\.rowHighlighted, highlighted)
                    .background(shape.fill(highlighted ? AnyShapeStyle(Color.accentColor)
                                           : selected ? AnyShapeStyle(Theme.selectionIdle)
                                           : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(Color.clear)))
                    .contentShape(shape)
                    .onHover { hovering = $0 }
            case .ring:
                content.overlay {
                    shape.strokeBorder(Theme.focus, lineWidth: 2.5).padding(-4)
                        .opacity(highlighted ? 1 : 0).allowsHitTesting(false)
                }
            }
        }
        // A plain tap: buttons inside the row win, so clicking "Mark Done" just does it, without selecting first.
        .onTapGesture { selection = id; list.focus() }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Drag an item onto another to move it there.
private struct Reorderable: ViewModifier {
    let id: UUID
    let ids: [UUID]
    var cornerRadius: CGFloat
    let move: (UUID, Int) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .draggable(id.uuidString)
            .dropDestination(for: String.self) { items, _ in
                guard let s = items.first, let dragged = UUID(uuidString: s), dragged != id,
                      ids.contains(dragged), let to = ids.firstIndex(of: id) else { return false }
                withAnimation(.spring(duration: 0.35, bounce: 0)) { move(dragged, to) }
                return true
            } isTargeted: { targeted = $0 }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(-4)
                    .opacity(targeted ? 1 : 0)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func keyboardList(ids: [UUID], selection: Binding<UUID?>, onReturn: @escaping (UUID) -> Void,
                      onSpace: @escaping (UUID) -> Void, onDelete: ((UUID) -> Void)? = nil,
                      autoFocus: Bool = true) -> some View {
        modifier(KeyboardList(ids: ids, selection: selection, onReturn: onReturn, onSpace: onSpace,
                              onDelete: onDelete, autoFocus: autoFocus))
    }

    func listItem(_ id: UUID, selection: Binding<UUID?>, cornerRadius: CGFloat = 7,
                  style: ListItemStyle = .fill) -> some View {
        modifier(ListItem(id: id, selection: selection, cornerRadius: cornerRadius, style: style))
    }

    func reorderable(_ id: UUID, in ids: [UUID], cornerRadius: CGFloat = 7, move: @escaping (UUID, Int) -> Void) -> some View {
        modifier(Reorderable(id: id, ids: ids, cornerRadius: cornerRadius, move: move))
    }
}
