/// The energy running or hiking takes at a given slope, from Minetti et al., "Energy cost
/// of walking and running at extreme uphill and downhill slopes" (2002).
struct MovingCost: Sendable {
    let activity: Activity

    /// Joules per kilogram per meter. The study covered slopes up to 45%.
    func joules(grade: Double) -> Double {
        let i = min(max(grade, -0.45), 0.45)
        switch activity {
        case .run: return ((((155.4 * i - 30.4) * i - 43.3) * i + 46.3) * i + 19.5) * i + 3.6
        case .hike: return ((((280.5 * i - 58.7) * i - 76.8) * i + 51.9) * i + 19.6) * i + 2.5
        }
    }

    func comparedToFlat(grade: Double) -> Double {
        joules(grade: grade) / joules(grade: 0)
    }

    func kilocalories(flatDistance: Double, bodyMass: Double) -> Double {
        flatDistance * joules(grade: 0) * bodyMass / 4184
    }
}
