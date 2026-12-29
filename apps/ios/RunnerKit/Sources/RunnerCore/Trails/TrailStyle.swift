import Foundation

/// Fills in the map style for one saved trail, so that everything in it comes
/// from files on the phone and nothing from the network.
public enum TrailStyle {
    /// `template` is TrailMap.json and `fonts` the folder with its letters.
    /// `colors` are the theme's, for names such as "@paper" in the template.
    /// `dimsTrail` leaves the brightest line to the way already walked, and
    /// `hidesTrail` leaves the map to draw on.
    public static func json(
        _ template: Data, for saved: SavedTrail, fonts: URL, colors: [String: String], dimsTrail: Bool = false, hidesTrail: Bool = false
    ) throws -> String {
        guard var style = try colored(JSONSerialization.jsonObject(with: template), colors) as? [String: Any],
              var layers = style["layers"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
        func source(_ values: [String: Any]) -> [String: Any] { values }
        var sources = ["map": source(["type": "vector", "url": "pmtiles://\(saved.map.absoluteString)"])]
        if let heights = saved.heights {
            sources["heights"] = [
                "type": "raster-dem", "url": "pmtiles://\(heights.absoluteString)", "encoding": "terrarium", "tileSize": 256,
            ]
        }
        if let contours = saved.contours { sources["contours"] = ["type": "geojson", "data": contours.absoluteString] }
        if !hidesTrail { sources["trail"] = ["type": "geojson", "data": shape(saved.trail)] }
        // A layer without its source would make the whole style fail.
        layers.removeAll { layer in (layer["source"] as? String).map { sources[$0] == nil } ?? false }
        if dimsTrail, let index = layers.firstIndex(where: { $0["id"] as? String == "trail" }),
           var paint = layers[index]["paint"] as? [String: Any] {
            paint["line-opacity"] = 0.55
            layers[index]["paint"] = paint
        }
        style["layers"] = layers
        style["sources"] = sources
        style["glyphs"] = "\(folder(fonts))/{fontstack}/{range}.pbf"
        let data = try JSONSerialization.data(withJSONObject: style, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// Puts the theme's colors in. A name it doesn't have is a mistake in the
    /// template, and MapLibre would leave out the whole map.
    private static func colored(_ part: Any, _ colors: [String: String]) throws -> Any {
        switch part {
        case let text as String where text.hasPrefix("@"):
            guard let color = colors[String(text.dropFirst())] else { throw CocoaError(.fileReadCorruptFile) }
            return color
        case let parts as [Any]: return try parts.map { try colored($0, colors) }
        case let parts as [String: Any]: return try parts.mapValues { try colored($0, colors) }
        default: return part
        }
    }

    private static func folder(_ url: URL) -> String {
        let text = url.absoluteString
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }

    private static func shape(_ trail: Trail) -> [String: Any] {
        func line(_ places: [RouteTrack.Place], isMain: Bool) -> [String: Any] {
            [
                "type": "Feature", "properties": ["main": isMain],
                "geometry": ["type": "LineString", "coordinates": places.map { [$0.longitude, $0.latitude] }],
            ]
        }
        let lines = [line(trail.places, isMain: true)] + trail.sidePlaces.map { line($0, isMain: false) }
        return ["type": "FeatureCollection", "features": lines]
    }
}
