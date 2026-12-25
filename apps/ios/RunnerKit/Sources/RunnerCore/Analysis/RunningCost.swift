/// The energy running takes at a given slope, from Minetti et al., "Energy cost
/// of walking and running at extreme uphill and downhill slopes" (2002).
enum RunningCost {
    /// Joules per kilogram per meter. The study covered slopes up to 45%.
    static func joules(grade: Double) -> Double {
        let i = min(max(grade, -0.45), 0.45)
        return ((((155.4 * i - 30.4) * i - 43.3) * i + 46.3) * i + 19.5) * i + 3.6
    }

    static func comparedToFlat(grade: Double) -> Double {
        joules(grade: grade) / joules(grade: 0)
    }

    static func kilocalories(flatDistance: Double, bodyMass: Double) -> Double {
        flatDistance * joules(grade: 0) * bodyMass / 4184
    }
}
