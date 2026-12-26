import Foundation
import RunnerCore

enum PlaceID: Hashable { case route(UUID), hill(UUID) }

/// A route or a hill. Both have the same rows and the same page.
enum MyPlace: Identifiable, Equatable {
    case route(MyRoute), hill(MyHill)

    var id: PlaceID {
        switch self {
        case .route(let route): .route(route.id)
        case .hill(let hill): .hill(hill.id)
        }
    }

    var isHill: Bool {
        if case .hill = self { true } else { false }
    }

    var name: String? {
        switch self {
        case .route(let route): route.name
        case .hill(let hill): hill.name
        }
    }

    var attempts: Attempts {
        switch self {
        case .route(let route): route.attempts
        case .hill(let hill): hill.attempts
        }
    }

    /// Runs the owner took out. Only a route has them.
    var removed: [Attempt] {
        if case .route(let route) = self { route.removed } else { [] }
    }

    /// With the start and finish, so only for a list that doesn't hide them.
    var outline: RouteShape? {
        if case .route(let route) = self { route.outline } else { nil }
    }

    var icon: String {
        switch self {
        case .route(let route): route.activity.icon
        case .hill: "mountain"
        }
    }

    func distance(_ format: RunFormat) -> String {
        switch self {
        case .route(let route): route.meters.map(format.distance) ?? "–"
        case .hill(let hill): format.distance(hill.meters)
        }
    }

    /// GPS decides where a hill's lines are crossed, which can be a few seconds
    /// off. A route's time is the one on the run page.
    func time(_ seconds: Double, _ format: RunFormat) -> String {
        (isHill ? "~" : "") + format.duration(seconds)
    }

    func spokenTime(_ seconds: Double, _ format: RunFormat) -> String {
        (isHill ? "about " : "") + format.spokenDuration(seconds)
    }

    /// The name, or else the distance.
    func title(_ format: RunFormat) -> String { name ?? distance(format) }
}
