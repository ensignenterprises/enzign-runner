import Foundation

/// One position from the phone.
struct Fix: Equatable, Sendable {
    var date: Date
    var latitude: Double
    var longitude: Double
    var altitude: Double
    /// Meters. Negative means it isn't valid.
    var accuracy: Double
    var altitudeAccuracy: Double

    /// Good enough to measure a run with. Indoors and in tunnels iOS falls back
    /// to Wi-Fi and cell towers, which aren't.
    var isUsable: Bool { accuracy >= 0 && accuracy <= 50 }
}

enum LocationAccess: Equatable {
    case unasked, denied
    /// Only the rough area, which is no use for distance.
    case approximate
    case allowed
}

/// Where positions and heights come from: the phone, or a made-up run in UI tests.
@MainActor
protocol RunSensors: AnyObject {
    var access: LocationAccess { get }
    /// The current time. UI tests run it faster.
    var now: Date { get }
    var onAccess: (() -> Void)? { get set }
    var onFix: ((Fix) -> Void)? { get set }
    /// Meters since the barometer started.
    var onHeight: ((Double) -> Void)? { get set }

    /// Asks for whatever is still missing.
    func requestAccess()
    func start()
    /// From here on, keeps going while the phone is locked.
    func keepRunning()
    func stop()
}
