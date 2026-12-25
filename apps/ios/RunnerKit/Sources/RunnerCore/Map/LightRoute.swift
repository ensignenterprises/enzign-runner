import Foundation

/// A route saved for the big map, with a place about every 20 m. It holds real
/// coordinates, so like `RouteTrack` it must never be shared.
struct LightRoute: Codable, Equatable, Sendable {
    /// The most meters between two places, unless the recorder left more.
    static let step = 20.0

    /// Each line as packed places, because there can be a million of them.
    private let whole: [Data]
    /// The same route without the area around the start and finish. Nil when
    /// the phone's privacy key couldn't be read.
    private let shown: [Data]?

    /// Nil when there is no route to draw.
    init?(_ recording: RunRecording, _ run: RunAnalysis, key: PrivacyKey?) {
        guard let track = RouteTrack(recording, run) else { return nil }
        whole = Self.packed(track)
        shown = key.map { key in RouteTrack(recording, run, hidingEndsWith: key).map(Self.packed) ?? [] }
    }

    var knowsEnds: Bool { shown != nil }

    /// Nil when nothing is left to draw, or it isn't known what to hide.
    func track(hidingEnds: Bool) -> RouteTrack? {
        RouteTrack(lines: ((hidingEnds ? shown : whole) ?? []).map(Self.unpacked))
    }

    private static func packed(_ track: RouteTrack) -> [Data] {
        track.lines.map { line in
            thinned(line).reduce(into: Data()) { data, place in
                let numbers = zip(place.numbers, scales).compactMap { Int32(exactly: ($0 * $1).rounded()) }
                // Leaves out a place that isn't on Earth instead of crashing on it.
                guard numbers.count == scales.count else { return }
                for number in numbers { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
            }
        }
    }

    private static func unpacked(_ data: Data) -> [RouteTrack.Place] {
        let bytes = [UInt8](data), size = 4 * scales.count
        return stride(from: 0, through: bytes.count - size, by: size).map { start in
            let numbers = scales.indices.map { index in
                let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[start + 4 * index + $1]) << (8 * UInt32($1)) }
                return Double(Int32(bitPattern: bits)) / scales[index]
            }
            return RouteTrack.Place(latitude: numbers[0], longitude: numbers[1], distance: numbers[2], time: numbers[3])
        }
    }

    /// About a centimeter for the place, and tenths of a meter and a second.
    private static let scales = [1e7, 1e7, 10, 10]

    private static func thinned(_ line: [RouteTrack.Place]) -> [RouteTrack.Place] {
        guard var kept = line.first, let last = line.last, line.count > 1 else { return line }
        var places = [kept]
        for (place, next) in zip(line.dropFirst(), line.dropFirst(2))
        where kept.meters(toLatitude: next.latitude, longitude: next.longitude) > step {
            places.append(place)
            kept = place
        }
        return places + [last]
    }
}

extension RouteTrack.Place {
    fileprivate var numbers: [Double] { [latitude, longitude, distance, time] }
}
