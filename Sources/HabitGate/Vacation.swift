import Foundation
import CoreLocation
import MapKit
import Combine

// MARK: - Vacation mode
//
// Pick a home city. When this Mac is more than a set distance from it, locks pause until you're back.
// Location is only checked at city accuracy, stays on this Mac, and is never stored beyond the home city.
// Blocks you've locked in with a commitment stay locked: vacation mode can't undo a promise.

@MainActor
final class Vacation: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Vacation()

    private enum Key {
        static let enabled = "vacation.enabled", manual = "vacation.manual", radius = "vacation.radiusKm"
        static let name = "vacation.homeName", lat = "vacation.homeLat", lon = "vacation.homeLon"
    }
    private let d = UserDefaults.standard

    /// Pause locks automatically when away from home.
    @Published var enabled: Bool { didSet { d.set(enabled, forKey: Key.enabled); refresh() } }
    /// "I'm on vacation now", for when location isn't available or you want it right away.
    @Published var manual: Bool { didSet { d.set(manual, forKey: Key.manual); changed() } }
    @Published var radiusKm: Double { didSet { d.set(radiusKm, forKey: Key.radius); changed() } }
    @Published private(set) var homeName: String?
    @Published private(set) var home: CLLocationCoordinate2D?

    @Published private(set) var lastLocation: CLLocation?
    @Published private(set) var currentCity: String?
    @Published private(set) var authorization: CLAuthorizationStatus
    @Published private(set) var locationError: String?

    private let manager = CLLocationManager()
    private var timer: Timer?

    override init() {
        enabled = d.bool(forKey: Key.enabled)
        manual = d.bool(forKey: Key.manual)
        let r = d.double(forKey: Key.radius)
        radiusKm = r == 0 ? 50 : r
        homeName = d.string(forKey: Key.name)
        if d.object(forKey: Key.lat) != nil {
            home = CLLocationCoordinate2D(latitude: d.double(forKey: Key.lat), longitude: d.double(forKey: Key.lon))
        }
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 5_000
        refresh(notify: false)  // the store reads `Vacation.shared`, so don't call back into it mid-init
    }

    // MARK: State

    /// Kilometres from home, once both are known.
    var distanceKm: Double? {
        guard let home, let lastLocation else { return nil }
        return lastLocation.distance(from: CLLocation(latitude: home.latitude, longitude: home.longitude)) / 1000
    }

    var isAwayFromHome: Bool { enabled && (distanceKm ?? 0) > radiusKm }

    /// Locks are paused (except locked-in blocks).
    var active: Bool { manual || isAwayFromHome }

    var locationAllowed: Bool { authorization == .authorizedAlways || authorization == .authorized }

    /// One line for Today and the menu bar.
    var summary: String? {
        guard active else { return nil }
        if manual { return "Vacation mode is on. Locks are paused until you turn it off." }
        let place = currentCity.map { " in \($0)" } ?? ""
        let home = homeName.map { " near \($0)" } ?? ""
        return "You're on vacation\(place). Locks are paused until you're back\(home)."
    }

    func setHome(name: String, coordinate: CLLocationCoordinate2D) {
        homeName = name; home = coordinate
        d.set(name, forKey: Key.name); d.set(coordinate.latitude, forKey: Key.lat); d.set(coordinate.longitude, forKey: Key.lon)
        changed()
    }

    /// Sets home to wherever this Mac is now.
    func useCurrentCityAsHome() {
        guard let loc = lastLocation else { requestLocation(); return }
        Task {
            let name = await Self.cityName(loc) ?? String(format: "%.2f, %.2f", loc.coordinate.latitude, loc.coordinate.longitude)
            setHome(name: name, coordinate: loc.coordinate)
        }
    }

    // MARK: Location

    func requestLocation() {
        locationError = nil
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }

    private func refresh(notify: Bool = true) {
        timer?.invalidate(); timer = nil
        if enabled {
            requestLocation()
            manager.startMonitoringSignificantLocationChanges()
            // A city-level check every 20 minutes is plenty to notice a trip.
            timer = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.manager.requestLocation() }
            }
        } else {
            manager.stopMonitoringSignificantLocationChanges()
        }
        if notify { changed() }
    }

    /// Block states depend on vacation mode, so redraw everything and re-check what's blocked.
    private func changed() {
        AppStore.shared.objectWillChange.send()
        AppStore.shared.evaluateTransitions()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let status = m.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if self.enabled, self.locationAllowed { self.manager.requestLocation() }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.lastLocation = loc
            self.locationError = nil
            self.currentCity = await Self.cityName(loc)
            self.changed()
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        let text = (error as? CLError)?.code == .denied
            ? "Location access is off for HabitGate. Turn it on in System Settings › Privacy & Security › Location Services."
            : "Couldn't find this Mac's location right now. HabitGate will try again."
        Task { @MainActor in self.locationError = text }
    }

    static func cityName(_ loc: CLLocation) async -> String? {
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(loc).first else { return nil }
        return p.locality ?? p.subAdministrativeArea ?? p.administrativeArea ?? p.country
    }
}

// MARK: - City search for the home picker

@MainActor
final class CitySearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" { didSet { completer.queryFragment = query } }
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        if #available(macOS 15, *) { completer.addressFilter = MKAddressFilter(including: [.locality]) }
    }

    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        let r = Array(c.results.prefix(6))
        Task { @MainActor in self.results = r }
    }

    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.results = [] }
    }

    /// Looks up the chosen suggestion's coordinate.
    func resolve(_ completion: MKLocalSearchCompletion) async -> (String, CLLocationCoordinate2D)? {
        let response = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
        guard let item = response?.mapItems.first else { return nil }
        return (completion.title, item.placemark.coordinate)
    }
}
