import AppKit
import SwiftUI
import SQLite3

// MARK: - Browser bridge (reads / redirects the active tab via AppleScript)

@MainActor
enum BrowserBridge {
    static let safariIDs: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]
    static let chromiumIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium",
    ]
    static let knownNames: [String: String] = [
        "com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome", "com.brave.Browser": "Brave",
        "com.microsoft.edgemac": "Microsoft Edge", "company.thebrowser.Browser": "Arc",
        "com.vivaldi.Vivaldi": "Vivaldi", "com.operasoftware.Opera": "Opera",
    ]

    /// WebKit browsers that use Safari's "current tab" scripting terms.
    static let safariLikeIDs: Set<String> = ["com.kagi.kagimacOS"]
    private static var detected: [String: Bool] = [:]

    static func isSafariStyle(_ id: String) -> Bool { safariIDs.contains(id) || safariLikeIDs.contains(id) }

    static func isSupported(_ id: String) -> Bool {
        if isSafariStyle(id) || chromiumIDs.contains(id) { return true }
        if let d = detected[id] { return d }
        let d = isScriptableChromium(id)
        detected[id] = d
        return d
    }

    /// Detects any Chromium-based browser (Helium, Thorium, Comet, Dia, Sidekick…) that supports AppleScript.
    private static func isScriptableChromium(_ id: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              let info = Bundle(url: url)?.infoDictionary,
              info["NSAppleScriptEnabled"] as? Bool == true else { return false }
        let decls = ((info["UTImportedTypeDeclarations"] as? [[String: Any]]) ?? [])
            + ((info["UTExportedTypeDeclarations"] as? [[String: Any]]) ?? [])
        if decls.contains(where: { ($0["UTTypeIdentifier"] as? String) == "org.chromium.extension" }) { return true }
        let fw = url.appendingPathComponent("Contents/Frameworks")
        let items = (try? FileManager.default.contentsOfDirectory(atPath: fw.path)) ?? []
        return items.contains { $0.hasSuffix(" Framework.framework") }
            && FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Resources/scripting.sdef").path)
    }

    /// Safari "Add to Dock" web apps (e.g. YT Music) run as their own app; return the site they open.
    private static var webAppHosts: [String: String?] = [:]
    static func webAppHost(_ id: String, url: URL?) -> String? {
        guard id.hasPrefix("com.apple.Safari.WebApp.") else { return nil }
        if let cached = webAppHosts[id] { return cached }
        var host: String?
        if let url, let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
           let manifest = info["Manifest"] as? [String: Any],
           let start = (manifest["start_url"] as? String) ?? (manifest["scope"] as? String) {
            host = Domain.host(fromURL: start)
        }
        webAppHosts[id] = host
        return host
    }

    /// Last AppleScript error number per browser (-1743 = Automation permission denied).
    static var lastError: [String: Int] = [:]
    private static var inFlight = Set<String>()

    private static func tabRef(_ bid: String) -> String {
        isSafariStyle(bid) ? "current tab of front window" : "active tab of front window"
    }

    /// Reads the active tab's URL off the main thread. Skips if a read for this browser is still pending
    /// (for example while macOS shows the Automation prompt), so requests never pile up.
    static func currentURL(_ bid: String, completion: @escaping @MainActor (String?) -> Void) {
        guard !inFlight.contains(bid) else { return }
        inFlight.insert(bid)
        ScriptRunner.shared.run("""
        with timeout of 3 seconds
            tell application id "\(bid)"
                if (count of windows) is 0 then return ""
                return URL of \(tabRef(bid))
            end tell
        end timeout
        """) { url, err in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    inFlight.remove(bid)
                    lastError[bid] = err
                    completion(url)
                }
            }
        }
    }

    static func redirect(_ bid: String, to url: String) {
        let url = url.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        ScriptRunner.shared.run("""
        with timeout of 3 seconds
            tell application id "\(bid)"
                if (count of windows) > 0 then set URL of \(tabRef(bid)) to "\(url)"
            end tell
        end timeout
        """) { _, _ in }
    }
}

/// Runs AppleScript on one dedicated background thread, so a slow or prompting browser never blocks the interface.
final class ScriptRunner: Thread, @unchecked Sendable {
    static let shared: ScriptRunner = {
        let t = ScriptRunner()
        t.name = "HabitGate.AppleScript"
        t.qualityOfService = .userInitiated
        t.start()
        t.ready.wait()
        return t
    }()

    private let ready = DispatchSemaphore(value: 0)
    private var runLoop: CFRunLoop!
    private var cache: [String: NSAppleScript] = [:]

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        var ctx = CFRunLoopSourceContext()
        let keepAlive = CFRunLoopSourceCreate(nil, 0, &ctx)
        CFRunLoopAddSource(runLoop, keepAlive, .defaultMode)
        ready.signal()
        CFRunLoopRun()
    }

    /// Calls `completion` on this background thread with the result string or the AppleScript error number.
    func run(_ source: String, completion: @escaping (String?, Int?) -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) { [self] in
            let script: NSAppleScript
            if let s = cache[source] { script = s } else {
                guard let s = NSAppleScript(source: source) else { completion(nil, -1); return }
                cache[source] = s; script = s
            }
            var err: NSDictionary?
            let r = script.executeAndReturnError(&err)
            if let err { completion(nil, err[NSAppleScript.errorNumber] as? Int ?? -1) }
            else { completion(r.stringValue, nil) }
        }
        CFRunLoopWakeUp(runLoop)
    }
}

// MARK: - Tracker + enforcement

@MainActor
final class UsageTracker {
    static let shared = UsageTracker()
    private var timer: Timer?
    private var tickCount = 0
    private var lastURLBundle: String?
    private var lastHost: String?
    let ownBundleID = Bundle.main.bundleIdentifier ?? "local.habitgate"

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { UsageTracker.shared.tick() }
        }
        AppStore.shared.frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        AppStore.shared.refreshScreenTime()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                let store = AppStore.shared
                store.frontBundle = app?.bundleIdentifier
                store.frontSince = Date()
                store.refreshScreenTime(throttle: 2)
                if let app { UsageTracker.shared.enforce(app: app) }
            }
        }
    }

    private var lastSignature = ""

    func tick() {
        let store = AppStore.shared
        tickCount += 1

        // Only tell SwiftUI to redraw when something visible changed (state, timer, live minutes),
        // plus a once-a-minute heartbeat for clocks and day changes.
        let sig = store.liveSignature()
        if sig != lastSignature || tickCount % 60 == 0 {
            lastSignature = sig
            store.clock = Date()
            store.evaluateTransitions()
        }

        if tickCount % 30 == 0 { store.refreshScreenTime() }
        if tickCount % 20 == 0 { store.saveIfDirty() }
        guard let app = NSWorkspace.shared.frontmostApplication, let bid = app.bundleIdentifier else { return }

        if bid != ownBundleID { enforce(app: app) }

        if BrowserBridge.isSupported(bid) {
            if tickCount % 2 == 0 || lastURLBundle != bid {
                lastURLBundle = bid
                BrowserBridge.currentURL(bid) { url in UsageTracker.shared.handleTab(url, bid: bid, app: app) }
            }
        } else {
            store.currentDomain = nil
            lastHost = nil
        }
    }

    /// Runs on the main thread when a tab read comes back.
    func handleTab(_ url: String?, bid: String, app: NSRunningApplication) {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bid else { return }
        if let e = BrowserBridge.lastError[bid], e == -1743 || e == -1744 { warnNoAutomation(app); return }
        let host = url.flatMap { Domain.host(fromURL: $0) }
        lastHost = host
        AppStore.shared.currentDomain = host
        guard let host else { return }
        let blocking = AppStore.shared.blockingBlocks(host: host)
        guard !blocking.isEmpty else { return }
        // Cover the page first, then clear the tab, so the blank page never shows on its own.
        LockOverlay.shared.show(.lock(blockIDs: blocking.map(\.id), subject: host))
        LockOverlay.shared.returnTarget = .init(bundleID: bid, url: url)
        BrowserBridge.redirect(bid, to: "about:blank")
        lastHost = nil
    }

    func enforce(app: NSRunningApplication) {
        guard let bid = app.bundleIdentifier, bid != ownBundleID else { return }
        if let host = BrowserBridge.webAppHost(bid, url: app.bundleURL) {
            let blocking = AppStore.shared.blockingBlocks(host: host)
            if !blocking.isEmpty {
                LockOverlay.shared.show(.lock(blockIDs: blocking.map(\.id), subject: app.localizedName ?? host))
                LockOverlay.shared.returnTarget = .init(bundleID: bid, url: nil)
                app.hide()
                return
            }
        }
        let blocking = AppStore.shared.blockingBlocks(app: bid)
        guard !blocking.isEmpty else { return }
        LockOverlay.shared.show(.lock(blockIDs: blocking.map(\.id), subject: app.localizedName ?? bid))
        LockOverlay.shared.returnTarget = .init(bundleID: bid, url: nil)
        app.hide()
    }

    private var warnedAutomation = Set<String>()
    /// Without Automation permission HabitGate can't see the tab, so say so once per launch instead of failing silently.
    func warnNoAutomation(_ app: NSRunningApplication) {
        let bid = app.bundleIdentifier ?? ""
        guard !warnedAutomation.contains(bid), AppStore.shared.blocks.contains(where: { !$0.domains.isEmpty && $0.isEnabled }) else { return }
        warnedAutomation.insert(bid)
        LockOverlay.shared.show(.automation(browser: app.localizedName ?? bid))
    }
}

// MARK: - Lock overlay window

enum OverlayContent: Equatable {
    /// An app or site is blocked.
    case lock(blockIDs: [UUID], subject: String)
    /// HabitGate can't read a browser's tabs.
    case automation(browser: String)
    /// Someone tried to quit while a block is locked in.
    case lockedIn(until: Date)
}

@MainActor
final class OverlayModel: ObservableObject {
    @Published var content: OverlayContent?
    /// Drives the content's grow-in / shrink-out alongside the window fade.
    @Published var presented = false
}

/// One persistent floating window. Its content changes in place (animated by SwiftUI) instead of being rebuilt.
@MainActor
final class LockOverlay {
    static let shared = LockOverlay()
    let model = OverlayModel()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible == true && !isHiding }

    /// What the lock took away (a hidden app, or the page a tab was on), so it can come back once the block opens.
    struct ReturnTarget { let bundleID: String; let url: String? }
    var returnTarget: ReturnTarget?

    /// Closes the overlay after an unlock and puts back what the lock took: unhides the app or reloads the page.
    func closeAndReturn() {
        let target = returnTarget
        returnTarget = nil
        hide()
        guard let target,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID).first else { return }
        app.unhide()
        app.activate()
        if let url = target.url { BrowserBridge.redirect(target.bundleID, to: url) }
    }

    /// Bumped by every show/hide, so a fade-out that is interrupted never finishes hiding the window.
    private var generation = 0
    private var isHiding = false

    func show(_ content: OverlayContent) {
        generation += 1
        let interruptingHide = isHiding
        isHiding = false
        let wasVisible = isVisible
        model.content = content
        let w = window ?? makeWindow()
        let size = NSSize(width: 520 * TextScale.value, height: 560 * TextScale.value)
        if w.frame.size != size { w.setContentSize(size) }
        NSApp.activate()
        if !wasVisible {
            w.center()
            w.alphaValue = 0
            model.presented = false
        }
        w.makeKeyAndOrderFront(nil)
        guard !wasVisible || interruptingHide else { return }
        // Fade from wherever the window is right now (0 if new, part-way if a hide was interrupted)
        // while the content grows in from 97%.
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduce ? 0.1 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            w.animator().alphaValue = 1
        }
        model.presented = true
    }

    func hide() {
        guard let w = window, w.isVisible, !isHiding else { return }
        returnTarget = nil
        generation += 1
        let gen = generation
        isHiding = true
        model.presented = false
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduce ? 0.1 : 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                let o = LockOverlay.shared
                // A show() during the fade wins: leave the window up.
                guard o.generation == gen else { return }
                o.isHiding = false
                w.orderOut(nil)
                o.model.content = nil
            }
        })
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.contentView = NSHostingView(rootView: OverlayView()
            .environmentObject(model)
            .environmentObject(AppStore.shared))
        window = w
        return w
    }
}

// MARK: - macOS Screen Time (reads knowledgeC.db; HabitGate needs Full Disk Access)

enum SystemScreenTime {
    struct Snapshot {
        var byDay: [String: DayUsage] = [:]
        var error: String?
    }

    static let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Knowledge/knowledgeC.db").path

    static let accessError = "HabitGate needs Full Disk Access to read macOS Screen Time. Turn it on in System Settings › Privacy & Security › Full Disk Access, then relaunch HabitGate."

    static func load(days: Int = 35) -> Snapshot {
        var db: OpaquePointer?
        let uri = "file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return Snapshot(error: accessError)
        }
        defer { sqlite3_close(db) }
        let since = Calendar.current.startOfDay(for: Date().addingTimeInterval(-Double(days) * 86400)).timeIntervalSinceReferenceDate
        var out = Snapshot()

        // Apps used on this Mac (rows synced from other devices have a device id and are skipped).
        let appSQL = """
        SELECT o.ZVALUESTRING, o.ZSTARTDATE, o.ZENDDATE FROM ZOBJECT o
        LEFT JOIN ZSOURCE s ON s.Z_PK = o.ZSOURCE
        WHERE o.ZSTREAMNAME = '/app/usage' AND o.ZENDDATE > ? AND s.ZDEVICEID IS NULL
        """
        guard rows(db, appSQL, since, { key, start, end in
            out.byDay[Day.key(Date(timeIntervalSinceReferenceDate: start)), default: DayUsage()].apps[key, default: 0] += end - start
        }) else {
            return Snapshot(error: accessError)
        }

        // Websites (macOS records these for Safari and Safari web apps).
        let webSQL = """
        SELECT m.Z_DKDIGITALHEALTHMETADATAKEY__WEBDOMAIN, o.ZSTARTDATE, o.ZENDDATE FROM ZOBJECT o
        JOIN ZSTRUCTUREDMETADATA m ON m.Z_PK = o.ZSTRUCTUREDMETADATA
        WHERE o.ZSTREAMNAME = '/app/webUsage' AND o.ZENDDATE > ?
        """
        _ = rows(db, webSQL, since) { domain, start, end in
            out.byDay[Day.key(Date(timeIntervalSinceReferenceDate: start)), default: DayUsage()]
                .sites[Domain.normalize(domain), default: 0] += end - start
        }
        return out
    }

    private static func rows(_ db: OpaquePointer?, _ sql: String, _ since: Double,
                             _ each: (String, Double, Double) -> Void) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since)
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return true }
            guard rc == SQLITE_ROW else { return false }
            guard let c = sqlite3_column_text(stmt, 0) else { continue }
            let start = sqlite3_column_double(stmt, 1), end = sqlite3_column_double(stmt, 2)
            if end > start { each(String(cString: c), start, end) }
        }
    }
}

// MARK: - App icons / discovery

@MainActor
enum AppCatalog {
    struct Entry: Identifiable, Hashable, Sendable { var id: String { bundleID }; let bundleID: String; let name: String; let path: String }
    private static var iconCache: [String: NSImage] = [:]

    static func icon(_ bundleID: String) -> NSImage {
        if let i = iconCache[bundleID] { return i }
        let img: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            img = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            img = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[bundleID] = img
        return img
    }

    /// Safe to call off the main thread.
    nonisolated static func installed() -> [Entry] {
        let fm = FileManager.default
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications",
                     "/System/Applications/Utilities", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var seen = Set<String>(), result: [Entry] = []
        func add(_ path: String) {
            guard let b = Bundle(path: path), let id = b.bundleIdentifier, !seen.contains(id) else { return }
            seen.insert(id)
            result.append(Entry(bundleID: id, name: fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""), path: path))
        }
        for root in roots {
            for item in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where item.hasSuffix(".app") {
                add((root as NSString).appendingPathComponent(item))
            }
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let p = app.bundleURL?.path { add(p) }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
