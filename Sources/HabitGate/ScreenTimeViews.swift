import SwiftUI
import Charts

struct ScreenTimeAccessBanner: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        if let err = store.screenTimeError {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hourglass").foregroundStyle(Theme.key).font(.system(size: 15, weight: .semibold))
                VStack(alignment: .leading, spacing: 10) {
                    Text(err).font(.ui).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open Full Disk Access") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }
                        .buttonStyle(FillButtonStyle())
                        Button("Try again") { store.refreshScreenTime() }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 640, alignment: .leading)
            .card(cornerRadius: 14)
        }
    }
}

struct ScreenTimeView: View {
    @EnvironmentObject var store: AppStore
    @State private var selectedDay = Day.key()

    var dayKeys: [String] { Day.keys(last: 7) }

    func apps(for day: String) -> [String: Double] {
        var a = store.usage[day]?.apps ?? [:]
        if day == Day.key(), let f = store.frontBundle { a[f, default: 0] += store.liveSeconds([f]) }
        return a
    }

    var body: some View {
        let totals = dayKeys.map { apps(for: $0).values.reduce(0, +) }
        let maxT = max(totals.max() ?? 1, 1)
        let selectedApps = apps(for: selectedDay)
        let selectedTotal = selectedApps.values.reduce(0, +)
        let avg = totals.reduce(0, +) / 7
        let loading = !store.screenTimeLoaded
        Page(title: "Screen Time", subtitle: "From macOS Screen Time on this Mac.") {
            ScreenTimeAccessBanner()
            Module(title: "This week", symbol: "calendar", trailing: "Daily average \(formatDuration(avg))") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(dayName(selectedDay)).font(.uiLarge).foregroundStyle(.secondary)
                    Text(formatDuration(selectedTotal)).font(.display(56, .thin)).monospacedDigit().foregroundStyle(Theme.ink)
                        .contentTransition(.numericText(value: selectedTotal))
                    Text(compare(selectedTotal, avg)).font(.ui).foregroundStyle(.secondary)
                }
                .redacted(reason: loading ? .placeholder : [])
                // Seven bars that share the card's width.
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(Array(dayKeys.enumerated()), id: \.offset) { i, k in
                        Button { selectedDay = k } label: {
                            VStack(spacing: 8) {
                                Capsule()
                                    .fill(k == selectedDay ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Theme.track))
                                    .frame(height: loading ? 4 : max(4, TextScale.pt(130) * totals[i] / maxT))
                                    .frame(width: TextScale.pt(18))
                                    .frame(height: TextScale.pt(130), alignment: .bottom)
                                Text(Day.date(k)?.formatted(.dateTime.weekday(.abbreviated)) ?? k)
                                    .font(k == selectedDay ? .uiStrong : .uiSmall)
                                    .foregroundStyle(k == selectedDay ? .primary : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(BarButtonStyle())
                        .help(formatDuration(totals[i]))
                        .accessibilityLabel("\(dayName(k)), \(formatDuration(totals[i]))")
                        .accessibilityAddTraits(k == selectedDay ? .isSelected : [])
                    }
                }
                .padding(.top, 8)
                .motion(.spring(duration: 0.45, bounce: 0), value: totals)
                .motion(.snappy(duration: 0.2), value: selectedDay)
            }
            AdaptiveColumns(minWidth: TextScale.pt(320), spacing: 16) {
                Module(title: "Apps", symbol: "square.grid.2x2") {
                    UsageList(rows: selectedApps.sorted { $0.value > $1.value }.prefix(12).map {
                        UsageRow(id: $0.key, label: store.appName($0.key), seconds: $0.value, bundleID: $0.key)
                    }, empty: "No app time recorded for this day.")
                }
                Module(title: "Websites", symbol: "safari") {
                    UsageList(rows: (store.usage[selectedDay]?.sites ?? [:]).sorted { $0.value > $1.value }.prefix(12).map {
                        UsageRow(id: $0.key, label: $0.key, seconds: $0.value, bundleID: nil)
                    }, empty: "macOS records website time in Safari and Safari web apps only.")
                }
            }
            .redacted(reason: loading ? .placeholder : [])
            .motion(value: selectedDay)
        }
        .onAppear { store.refreshScreenTime(throttle: 2) }
    }

    func dayName(_ k: String) -> String {
        k == Day.key() ? "Today" : (Day.date(k)?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? k)
    }

    func compare(_ t: Double, _ avg: Double) -> String {
        guard avg > 60 else { return "Not enough history yet for a weekly average." }
        let diff = t - avg
        if abs(diff) < 300 { return "About your daily average of \(formatDuration(avg))." }
        return "\(formatDuration(abs(diff))) \(diff > 0 ? "more" : "less") than your daily average of \(formatDuration(avg))."
    }
}

struct UsageRow: Identifiable { let id: String; let label: String; let seconds: Double; let bundleID: String? }

struct UsageList: View {
    let rows: [UsageRow]
    var empty: String
    var body: some View {
        let maxS = rows.map(\.seconds).max() ?? 1
        VStack(alignment: .leading, spacing: 14) {
            if rows.isEmpty { Text(empty).font(.ui).foregroundStyle(.secondary) }
            ForEach(rows) { r in
                HStack(spacing: 12) {
                    if let b = r.bundleID { AppIcon(bundleID: b, size: 24) }
                    else { Image(systemName: "globe").foregroundStyle(Theme.inkSoft).frame(width: TextScale.pt(24)).accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(r.label).font(.ui).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer()
                            Text(formatDuration(r.seconds)).font(.ui).monospacedDigit().foregroundStyle(Theme.inkSoft)
                        }
                        GeometryReader { g in
                            Capsule().fill(Theme.fill.gradient).frame(width: max(3, g.size.width * r.seconds / maxS))
                        }
                        .frame(height: 4)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var loginOn = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var browserStatus: [String: String] = [:]
    @AppStorage(TextScale.key) private var textScale = 1.0
    @AppStorage(Feedback.soundKey) private var playSounds = true

    var runningBrowsers: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { BrowserBridge.isSupported($0.bundleIdentifier ?? "") }
    }

    var body: some View {
        Form {
            Section("Appearance") {
                VStack(alignment: .leading, spacing: 6) {
                    Slider(value: $textScale, in: 1...2, step: 0.25) { Text("Text size") } minimumValueLabel: {
                        Text("A").font(.system(size: 11))
                    } maximumValueLabel: {
                        Text("A").font(.system(size: 17))
                    }
                    Text("\(Int(textScale * 100))%").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Toggle("Play a sound when a block opens", isOn: $playSounds)
            }
            VacationSettings()
            Section("Startup") {
                Toggle("Open HabitGate at login", isOn: $loginOn)
                    .onChange(of: loginOn) { _, v in
                        do { try LoginItem.set(v); loginError = nil } catch { loginError = error.localizedDescription; loginOn = LoginItem.isEnabled }
                    }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Text("Keep HabitGate running so blocks and tracking stay on. While a block is locked in, HabitGate refuses to quit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Website blocking & tracking") {
                Text("HabitGate reads the active tab of Safari, Chrome, Arc, Brave, Edge, Vivaldi and Opera. macOS asks once per browser for permission to control it. Firefox can't be scripted, so block it as an app if you need to.")
                    .font(.caption).foregroundStyle(.secondary)
                if runningBrowsers.isEmpty { Text("Open a browser, then test access here.").foregroundStyle(.secondary) }
                ForEach(runningBrowsers, id: \.processIdentifier) { app in
                    let bid = app.bundleIdentifier ?? ""
                    HStack {
                        Image(nsImage: app.icon ?? NSImage()).resizable().frame(width: 20, height: 20)
                        Text(app.localizedName ?? bid)
                        Spacer()
                        Text(browserStatus[bid] ?? "").font(.caption).foregroundStyle(.secondary)
                        Button("Test access") {
                            browserStatus[bid] = "Checking…"
                            BrowserBridge.currentURL(bid) { url in
                                if let e = BrowserBridge.lastError[bid] {
                                    browserStatus[bid] = e == -1743 ? "Denied: allow in Privacy › Automation" :
                                        e == -1712 ? "Timed out: \(app.localizedName ?? "the browser") didn't answer" : "Error \(e)"
                                } else {
                                    browserStatus[bid] = "Working: \(url.flatMap { Domain.host(fromURL: $0) } ?? "no tab open")"
                                }
                            }
                        }
                    }
                }
                Button("Open Automation settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
                if let d = store.currentDomain { Text("Current site: \(d)").font(.caption) }
            }
            Section("Screen Time") {
                ScreenTimeAccessBanner()
                Text(store.screenTimeError == nil ? "Connected to macOS Screen Time. App-usage habits, app limits and the Screen Time tab use Apple's numbers. HabitGate doesn't keep its own tracking." :
                        "App-usage habits, app limits and the Screen Time tab use macOS Screen Time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Shortcuts / URL scheme") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("habitgate://log?habit=Read&amount=5      add progress")
                    Text("habitgate://set?habit=Read&amount=20     set progress")
                    Text("habitgate://complete?habit=Stretch       mark done")
                    Text("habitgate://timer?habit=Deep%20work      start/stop timer")
                }
                .font(.caption.monospaced()).textSelection(.enabled)
                Text("Use these from Apple Shortcuts (Open URL), Raycast, cron or other apps, for example to log Anki reviews or workouts.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Data") {
                Button("Show data file in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppStore.dataURL]) }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 760 * TextScale.value)
        .frame(maxWidth: .infinity)
        .navigationTitle("")
    }
}

/// Day bars: brighten on hover, sink slightly on press, like the app's other controls.
private struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Bar(configuration: configuration) }
    private struct Bar: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .brightness(configuration.isPressed ? -0.06 : hovering ? 0.06 : 0)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1, anchor: .bottom)
                .animation(.snappy(duration: 0.14), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}


// MARK: - Vacation settings

struct VacationSettings: View {
    @ObservedObject private var vacation = Vacation.shared
    @StateObject private var search = CitySearch()
    @State private var editingHome = false

    var body: some View {
        Section {
            Toggle("Pause locks when I'm away from home", isOn: $vacation.enabled)

            if vacation.enabled {
                LabeledContent("Home city") {
                    if let name = vacation.homeName, !editingHome {
                        HStack {
                            Text(name)
                            Button("Change…") { editingHome = true; search.query = "" }
                        }
                    } else {
                        Button("Use My Current City") { vacation.useCurrentCityAsHome(); editingHome = false }
                    }
                }
                if vacation.homeName == nil || editingHome {
                    TextField("Search for a city", text: $search.query)
                    ForEach(search.results, id: \.self) { r in
                        Button {
                            Task {
                                if let (name, coord) = await search.resolve(r) {
                                    vacation.setHome(name: name, coordinate: coord)
                                    editingHome = false; search.query = ""
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.title)
                                if !r.subtitle.isEmpty { Text(r.subtitle).font(.caption).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Picker("Away means farther than", selection: $vacation.radiusKm) {
                    Text("25 km").tag(25.0)
                    Text("50 km").tag(50.0)
                    Text("100 km").tag(100.0)
                    Text("250 km").tag(250.0)
                }

                status
            }

            Toggle("I'm on vacation now", isOn: $vacation.manual)
        } header: {
            Text("Vacation")
        } footer: {
            Text("While you're away, blocks open and habits don't hold anything closed. Blocks you've locked in stay locked. HabitGate checks this Mac's location at city level, and it never leaves your Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var status: some View {
        if let error = vacation.locationError {
            VStack(alignment: .leading, spacing: 6) {
                Text(error).font(.caption).foregroundStyle(.secondary)
                Button("Open Location Services") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                }
            }
        } else if vacation.homeName == nil {
            Text("Pick a home city to turn this on.").font(.caption).foregroundStyle(.secondary)
        } else if let km = vacation.distanceKm {
            let place = vacation.currentCity ?? "here"
            Text(vacation.isAwayFromHome
                 ? "You're in \(place), \(Int(km.rounded())) km from home. Locks are paused."
                 : "You're in \(place), \(Int(km.rounded())) km from home. Locks work as usual.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            HStack {
                Text("Finding this Mac's location…").font(.caption).foregroundStyle(.secondary)
                Button("Check Now") { vacation.requestLocation() }
            }
        }
    }
}
