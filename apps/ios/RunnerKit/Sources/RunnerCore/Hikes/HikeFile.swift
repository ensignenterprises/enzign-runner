import Foundation

/// A hike as a file for someone else: GeoJSON, which other maps can show too. It
/// has the drawn line, the name and the notes, and what was worked out from the
/// map. Nothing in it comes from a recording.
public enum HikeFile {
    public enum Problem: Error { case notAHike }

    /// Larger files are something else.
    public static let largest = 1 << 20
    public static let longestName = 80, longestNotes = 500

    private struct Feature: Codable {
        struct About: Codable {
            var name: String
            var notes: String?
            var climb: Double?
            var descent: Double?
            var level: Int?
            var heights: [Double]?
        }

        struct Shape: Codable {
            var type = "LineString"
            var coordinates: [[Double]]
        }

        var type = "Feature"
        var properties: About
        var geometry: Shape
    }

    /// For a friend, with everything the app shows.
    public static func data(_ trail: Trail) throws -> Data {
        try encoded(Feature(
            properties: .init(
                name: trail.name, notes: trail.notes, climb: trail.climb, descent: trail.descent, level: trail.level?.rawValue,
                heights: trail.heights.isEmpty ? nil : trail.heights
            ),
            geometry: .init(coordinates: coordinates(trail.places))
        ))
    }

    /// Checks everything, because it can come from anyone.
    public static func trail(_ data: Data, id: String) throws -> Trail {
        guard data.count <= largest, let file = try? JSONDecoder().decode(Feature.self, from: data), file.type == "Feature",
              file.geometry.type == "LineString", (2...20_000).contains(file.geometry.coordinates.count),
              file.geometry.coordinates.allSatisfy({ $0.count >= 2 && $0.allSatisfy(\.isFinite) && abs($0[0]) <= 180 && abs($0[1]) <= 85 })
        else { throw Problem.notAHike }
        let about = file.properties
        guard let name = cleaned(about.name, longest: longestName) else { throw Problem.notAHike }
        let line = Trail.withDistances(file.geometry.coordinates.map {
            RouteTrack.Place(latitude: $0[1], longitude: $0[0], distance: 0, time: 0)
        })
        guard let first = line.first, let last = line.last else { throw Problem.notAHike }
        let trail = Trail(
            id: id, name: name, area: nil,
            isLoop: first.meters(toLatitude: last.latitude, longitude: last.longitude) < 30 && last.distance > 500,
            climb: about.climb, descent: about.descent, level: about.level.flatMap(Trail.Level.init), heights: about.heights ?? [],
            notes: about.notes.flatMap { cleaned($0, longest: longestNotes) }, line: line
        )
        guard trail.isSound else { throw Problem.notAHike }
        return trail
    }

    /// Without control characters and spaces around it. Nil when nothing is
    /// left. `longest` counts like the tool does, where some letters are two.
    public static func cleaned(_ text: String, longest: Int) -> String? {
        let kept = String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" }))
        var short = "", count = 0
        for letter in kept.trimmingCharacters(in: .whitespacesAndNewlines) {
            count += letter.unicodeScalars.count
            guard count <= longest else { break }
            short.append(letter)
        }
        short = short.trimmingCharacters(in: .whitespacesAndNewlines)
        return short.isEmpty ? nil : short
    }

    // MARK: For everyone

    /// Why a hike can't go to GitHub, by the rules of tools/trails/hikes.py.
    public enum Refusal: Error { case name, link, long }

    /// GitHub refuses addresses that are much longer.
    private static let longestAddress = 7500

    /// GitHub's page for a new file, filled in. The person sees all of it there
    /// before they send it. `region` is such as "us/new-hampshire".
    public static func page(for trail: Trail, region: String, repository: String) throws -> URL {
        guard let name = cleaned(trail.name, longest: longestName), name.unicodeScalars.count >= 3,
              name.lowercased().unicodeScalars.contains(where: { ("a"..."z").contains($0) || ("0"..."9").contains($0) }) else { throw Refusal.name }
        let notes = trail.notes.flatMap { cleaned($0, longest: longestNotes) }
        // The tool puts them right after each other, too.
        guard (name + (notes ?? "")).range(of: #"https?:|www\.|@"#, options: [.regularExpression, .caseInsensitive]) == nil else { throw Refusal.link }
        for most in [110, 80, 60, 40] {
            let line = coordinates(short(trail.places, atMost: most))
            let file = Feature(properties: .init(name: name, notes: notes), geometry: .init(coordinates: line))
            let page = try page(with: file, name: name, region: region, repository: repository)
            if page.absoluteString.utf8.count <= longestAddress { return page }
        }
        throw Refusal.long
    }

    private static func page(with file: Feature, name: String, region: String, repository: String) throws -> URL {
        let folder = region.split(separator: "/").map { slug(String($0)) }.joined(separator: "/")
        guard var page = URLComponents(string: "https://github.com/\(repository)/new/main/trails/\(folder)") else { throw Refusal.name }
        page.queryItems = [
            URLQueryItem(name: "filename", value: "\(slug(name)).geojson"),
            URLQueryItem(name: "value", value: String(decoding: try encoded(file), as: UTF8.self)),
        ]
        // GitHub would read a plus as a space.
        page.percentEncodedQuery = page.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = page.url else { throw Refusal.name }
        return url
    }

    /// Few enough places for an address. The tool finds the way between them
    /// again.
    private static func short(_ line: [RouteTrack.Place], atMost most: Int) -> [RouteTrack.Place] {
        var tolerance = 4.0, short = RouteTrack.simplified(line, tolerance: tolerance)
        while short.count > most {
            tolerance *= 1.4
            short = RouteTrack.simplified(line, tolerance: tolerance)
        }
        return short
    }

    /// Such as "eagle-peak-loop".
    static func slug(_ text: String) -> String {
        let plain = TrailList.plain(text).unicodeScalars.map { ("a"..."z").contains($0) || ("0"..."9").contains($0) ? Character($0) : " " }
        let slug = String(plain).split(separator: " ").joined(separator: "-")
        return slug.isEmpty ? "hike" : slug
    }

    private static func coordinates(_ line: [RouteTrack.Place]) -> [[Double]] {
        func short(_ degrees: Double) -> Double { (degrees * 1e5).rounded() / 1e5 }
        return line.map { [short($0.longitude), short($0.latitude)] }
    }

    private static func encoded(_ file: Feature) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(file)
    }
}
