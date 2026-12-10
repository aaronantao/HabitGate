import SwiftUI
import AppKit

@MainActor
enum DesignRender {
    static func run(to dir: String) {
        _ = NSApplication.shared
        let store = AppStore.shared
        store.refreshScreenTime()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let lockIDs = store.blocks.map(\.id)
        func sky<V: View>(_ v: V) -> AnyView { AnyView(ZStack { Theme.paper; v }) }
        let screens: [(String, AnyView, CGSize)] = [
            ("window", AnyView(ContentView()), CGSize(width: 1180, height: 820)),
            ("today", sky(TodayView()), CGSize(width: 1000, height: 1000)),
            ("today-narrow", sky(TodayView()), CGSize(width: 560, height: 1300)),
            ("habits", sky(HabitsView()), CGSize(width: 1000, height: 900)),
            ("habits-narrow", sky(HabitsView()), CGSize(width: 560, height: 900)),
            ("blocks", sky(BlocksView()), CGSize(width: 1000, height: 500)),
            ("screentime", sky(ScreenTimeView()), CGSize(width: 1000, height: 1000)),
            ("settings", sky(SettingsView()), CGSize(width: 900, height: 700)),
            ("lock", sky(LockView(blockIDs: lockIDs, subject: "YouTube") {}), CGSize(width: 520, height: 560)),
            ("notice", sky(NoticeView(symbol: "hand.raised.fill", tint: Theme.key, wash: Theme.keyWash, title: "Allow HabitGate to see Helium", message: "Website blocks don't work in Helium yet. Turn on Helium under HabitGate in System Settings › Privacy & Security › Automation.", primary: "Open Automation settings", primaryAction: {}, secondary: "Not now")), CGSize(width: 520, height: 560)),
            ("menubar", AnyView(MenuBarView()), CGSize(width: 340, height: 520)),
        ]
        // The main window and overlay are always dark-on-sky now; the menu bar still follows the system.
        for (scheme, name) in [(ColorScheme.dark, "dark"), (.light, "light")] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            for (id, view, size) in screens where scheme == .dark || id == "menubar" {
                let v = view.environmentObject(store).environmentObject(NavState.shared).environment(\.colorScheme, scheme)
                    .frame(width: size.width, height: size.height)
                    .background(id == "menubar" ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.clear))
                let host = NSHostingView(rootView: v)
                host.frame = NSRect(origin: .zero, size: size)
                host.appearance = NSApp.appearance
                let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                win.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = URL(fileURLWithPath: dir).appendingPathComponent("\(id)-\(name).png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                print("wrote", url.lastPathComponent)
            }
        }
    }
}
