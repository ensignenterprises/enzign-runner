import CoreLocation
import CoreMotion

/// The phone's own GPS and barometer.
@MainActor
final class PhoneSensors: NSObject, RunSensors {
    var onAccess: (() -> Void)?
    var onFix: ((Fix) -> Void)?
    var onHeight: ((Double) -> Void)?

    private let locations = CLLocationManager()
    private let altimeter = CMAltimeter()
    private var background: CLBackgroundActivitySession?
    private var isStarted = false

    override init() {
        super.init()
        locations.activityType = .fitness
        locations.desiredAccuracy = kCLLocationAccuracyBest
        // iOS would stop at a long rest and might not start again.
        locations.pausesLocationUpdatesAutomatically = false
        locations.delegate = self
    }

    var now: Date { .now }

    var access: LocationAccess {
        switch locations.authorizationStatus {
        case .notDetermined: .unasked
        case .authorizedWhenInUse, .authorizedAlways:
            locations.accuracyAuthorization == .fullAccuracy ? .allowed : .approximate
        default: .denied
        }
    }

    func requestAccess() {
        switch access {
        case .unasked: locations.requestWhenInUseAuthorization()
        case .approximate: locations.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Record")
        case .denied, .allowed: break
        }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        locations.startUpdatingLocation()
        guard CMAltimeter.isRelativeAltitudeAvailable() else { return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] change, _ in
            guard let meters = change?.relativeAltitude.doubleValue else { return }
            MainActor.assumeIsolated { self?.onHeight?(meters) }
        }
    }

    func keepRunning() {
        locations.allowsBackgroundLocationUpdates = true
        // Must begin while the app is open, and lasts as long as it is held.
        background = CLBackgroundActivitySession()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        locations.stopUpdatingLocation()
        locations.allowsBackgroundLocationUpdates = false
        altimeter.stopRelativeAltitudeUpdates()
        background?.invalidate()
        background = nil
    }
}

/// The location manager was made on the main thread, so it calls back there.
extension PhoneSensors: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            // Starting before access was granted did nothing.
            if isStarted, access == .allowed { locations.startUpdatingLocation() }
            onAccess?()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations found: [CLLocation]) {
        let fixes = found.map { place in
            Fix(
                date: place.timestamp, latitude: place.coordinate.latitude, longitude: place.coordinate.longitude,
                altitude: place.altitude, accuracy: place.horizontalAccuracy, altitudeAccuracy: place.verticalAccuracy
            )
        }
        MainActor.assumeIsolated { for fix in fixes { onFix?(fix) } }
    }

    /// GPS reports losing its position for a while, and finds it again by itself.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
