import SwiftUI
import AppKit
import ServiceManagement

@main
struct HabitGateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = AppStore.shared
    @StateObject private var nav = NavState.shared

    init() {
        // Diagnostic: `HabitGate --dump-screentime` prints what HabitGate reads from macOS Screen Time.
        if CommandLine.arguments.contains("--dump-screentime") {
            let snap = SystemScreenTime.load(days: 7)
            if let e = snap.error { print("ERROR:", e) }
            for day in snap.byDay.keys.sorted() {
                let u = snap.byDay[day]!
                let top = u.apps.sorted { $0.value > $1.value }.prefix(3).map { "\($0.key)=\(Int($0.value / 60))m" }
                print(day, String(format: "%.2fh", u.totalApps / 3600), top.joined(separator: " "), "sites:", u.sites.count)
            }
            exit(0)
        }
        // Diagnostic: `HabitGate --render <dir>` writes PNGs of each screen (light and dark) for design review.
        if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
            MainActor.assumeIsolated { DesignRender.run(to: CommandLine.arguments[i + 1]) }
            exit(0)
        }
    }

    var body: some Scene {
        Window("HabitGate", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(nav)
                .frame(minWidth: 640, minHeight: 520)
        }
        .defaultSize(width: 1080, height: 720)
        // The sky runs right up under the window buttons; the glass sidebar sits beneath them.
        .windowToolbarStyle(.unified)
        .commands { HabitGateCommands(nav: nav, store: store) }

        // HabitGate › Settings… (⌘,) opens a standard settings window.
        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 600, height: 620)
        }

        MenuBarExtra {
            MenuBarView().environmentObject(store).environmentObject(nav)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var poweringOff = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { UsageTracker.shared.start(); _ = Vacation.shared }
        DockPresence.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            self?.poweringOff = true
        }
    }

    /// Launching HabitGate again (Spotlight, Finder, Launchpad) while it runs in the menu bar opens the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            MainActor.assumeIsolated {
                DockPresence.openMain?()
                NSApp.activate()
            }
        }
        return true
    }

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: s) else { return }
        MainActor.assumeIsolated { AppStore.shared.handle(url: url) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let store = AppStore.shared
            if store.anyCommitted && !poweringOff {
                // Explain in the overlay instead of a blocking alert, so tracking keeps running.
                let until = store.blocks.compactMap { $0.isCommitted ? $0.commitmentUntil : nil }.max() ?? Date()
                LockOverlay.shared.show(.lockedIn(until: until))
                return .terminateCancel
            }
            store.commitTimer()
            store.save()
            return .terminateNow
        }
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// Shows the Dock icon only while the main window is open. Closed, HabitGate keeps running in the menu bar.
enum DockPresence {
    /// Opens the main window; captured from the menu bar label, which is always alive.
    @MainActor static var openMain: (() -> Void)?

    static func start() {
        let nc = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                     NSWindow.didMiniaturizeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in update() }
        }
        // The window is still on screen while it closes, so look again just after.
        nc.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async { update() }
        }
        // SwiftUI puts the Dock icon back whenever the app is activated, even with no window open; undo that.
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async { update() }
        }
        update()
    }

    /// A normal, titled document-style window: the main window, not the menu bar panel or the lock overlay.
    private static func isAppWindow(_ w: NSWindow) -> Bool {
        w.styleMask.contains(.titled) && w.level == .normal && !(w is NSPanel)
            && (w.isVisible || w.isMiniaturized)
    }

    static func update() {
        let wantsDock = NSApp.windows.contains(where: isAppWindow)
        let policy: NSApplication.ActivationPolicy = wantsDock ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if wantsDock { NSApp.activate() }
    }
}

/// The menu bar shows the emoji of every habit finished today, then how many are done: "📚🧘 2/3".
struct MenuBarLabel: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var vacation = Vacation.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let habits = store.habits
        // A plane instead of the sprout while vacation mode has paused the locks.
        let lead = vacation.active ? "✈️" : "🌱"
        let done = habits.filter { store.isComplete($0) }
        let shown = done.prefix(5).map { $0.emoji.isEmpty ? "✅" : $0.emoji }.joined()
        let extra = done.count > 5 ? "+\(done.count - 5)" : ""
        let text: String = {
            if habits.isEmpty { return lead }
            if done.isEmpty { return "\(lead) 0/\(habits.count)" }
            if done.count == habits.count { return shown + extra + " 🎉" }
            return shown + extra + " \(done.count)/\(habits.count)"
        }()
        Text(text)
            .monospacedDigit()
            .accessibilityLabel((habits.isEmpty ? "HabitGate"
                                : "HabitGate, \(done.count) of \(habits.count) habits done")
                                + (vacation.active ? ", on vacation" : ""))
            .onAppear { DockPresence.openMain = { openWindow(id: "main") } }
    }
}

