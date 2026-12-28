#if DEBUG
import Foundation
import RunnerCore

/// A real corner of New Hampshire from files in the app, so UI tests don't
/// need the web. Only one trail's map is in it.
struct SampleTrailSource: TrailSource {
    func catalog() async throws -> Data {
        // Around the whole state, and more.
        let around: [(latitude: Double, longitude: Double)] = [(42, -73), (42, -70), (46, -70), (46, -73), (42, -73)]
        let file: [String: Any] = ["name": "sample-trails.json", "bytes": 670_000]
        let region: [String: Any] = [
            "id": "us/new-hampshire", "name": "New Hampshire", "count": 30, "trails": file,
            "map": ["name": "sample-map.pmtiles", "bytes": 105_000_000], "outline": [TrailCatalog.outline(around)],
        ]
        return try JSONSerialization.data(withJSONObject: ["version": 1, "regions": [region]])
    }

    /// Some of the trails, for hikes along them. The last is the first again.
    static func hiked() -> [Trail] {
        let all = (try? TrailList(data: Data(contentsOf: url("sample-trails", "json"))))?.trails ?? []
        return ["Old Jackson Road", "Raymond Path", "Tuckerman Ravine and Lion Head Loop", "Old Jackson Road"]
            .compactMap { name in all.first { $0.name == name } }
    }

    func list(_ file: TrailCatalog.File) async throws -> Data { try Data(contentsOf: Self.url("sample-trails", "json")) }
    func map(_ file: TrailCatalog.File) -> any ByteSource { Self.map }

    func ground(_ tile: MapTile) async throws -> Data? {
        // Long enough to see it.
        try await Task.sleep(for: .milliseconds(150))
        return try await TileArchive(Self.heights).tiles([tile])[tile]
    }

    private static let map = BundledFile(url: url("sample-map", "pmtiles"))
    private static let heights = BundledFile(url: url("sample-heights", "pmtiles"))

    private static func url(_ name: String, _ type: String) -> URL {
        Bundle.main.url(forResource: name, withExtension: type) ?? URL(filePath: "/missing")
    }
}

private struct BundledFile: ByteSource {
    let url: URL

    func bytes(_ range: Range<Int>) async throws -> Data {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return Data(data[min(range.lowerBound, data.count)..<min(range.upperBound, data.count)])
    }
}

extension TrailsModel {
    /// At the trailhead in Pinkham Notch.
    static func forSamples() -> TrailsModel {
        let fix = Fix(date: .now, latitude: 44.2571, longitude: -71.2527, altitude: 620, accuracy: 5, altitudeAccuracy: 5)
        return TrailsModel(
            source: SampleTrailSource(), folder: .emptyForSamples("SampleTrails"), whereabouts: Whereabouts(fixed: fix)
        )
    }
}
#endif
