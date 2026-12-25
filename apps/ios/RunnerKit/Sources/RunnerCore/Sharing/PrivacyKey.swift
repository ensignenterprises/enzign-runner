import Foundation

/// Moves the hidden circles in a shared route off center, so the gap doesn't
/// point at someone's home.
///
/// Make one per phone, keep it there and never share it. The same place always
/// moves the same way; a new random shift each time could be averaged out.
public struct PrivacyKey: Codable, Equatable, Sendable {
    static let shift = 50.0...150.0
    private let value: UInt64

    public init() { value = .random(in: .min ... .max) }
    init(value: UInt64) { self.value = value }

    func center(near point: RoutePoint) -> RoutePoint {
        // Places in the same square of about 1 km share a shift.
        let row = Int64((point.latitude * 100).rounded(.down))
        let column = Int64((point.longitude * 100).rounded(.down))
        var bits = Self.mix(value ^ UInt64(bitPattern: row))
        bits = Self.mix(bits ^ UInt64(bitPattern: column))
        bits = Self.mix(bits ^ value)
        let angle = Double(bits >> 32) / 4_294_967_296 * 2 * .pi
        let share = Double(bits & 0xFFFF_FFFF) / 4_294_967_296
        let length = Self.shift.lowerBound + share * (Self.shift.upperBound - Self.shift.lowerBound)

        var moved = point
        moved.latitude += length * cos(angle) / 111_195
        moved.longitude += length * sin(angle) / (111_195 * max(0.01, cos(point.latitude * .pi / 180)))
        return moved
    }

    /// The SplitMix64 finalizer.
    private static func mix(_ input: UInt64) -> UInt64 {
        var z = input &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
