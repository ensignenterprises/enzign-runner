import CoreLocation
import Observation

/// Where the phone is while a trail screen is open. It stays on the phone.
@MainActor @Observable
final class Whereabouts: NSObject {
    private(set) var fix: Fix?
    private(set) var isDenied = false

    private let locations = CLLocationManager()
    /// UI tests always are in the same place.
    private let fixed: Fix?
    /// Screens that need it right now.
    private var users = 0

    init(fixed: Fix? = nil) {
        self.fixed = fixed
        super.init()
        locations.activityType = .fitness
        locations.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        locations.distanceFilter = 10
        locations.delegate = self
    }

    /// Follows the phone for as long as the task runs.
    func follow() async {
        users += 1
        start()
        // Ends when the screen goes away.
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        users -= 1
        if users == 0 { locations.stopUpdatingLocation() }
    }

    private func start() {
        if let fixed { return fix = fixed }
        isDenied = [.denied, .restricted].contains(locations.authorizationStatus)
        if locations.authorizationStatus == .notDetermined { locations.requestWhenInUseAuthorization() }
        locations.startUpdatingLocation()
    }
}

/// The location manager was made on the main thread, so it calls back there.
extension Whereabouts: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            // Starting before access was granted did nothing.
            if users > 0 { start() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations found: [CLLocation]) {
        guard let place = found.last, place.horizontalAccuracy >= 0 else { return }
        let fix = Fix(
            date: place.timestamp, latitude: place.coordinate.latitude, longitude: place.coordinate.longitude,
            altitude: place.altitude, accuracy: place.horizontalAccuracy, altitudeAccuracy: place.verticalAccuracy
        )
        MainActor.assumeIsolated { self.fix = fix }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
