import Foundation

/// A trail on the phone with the map around it.
public struct SavedTrail: Equatable, Identifiable, Sendable {
    public let trail: Trail
    /// Such as "us/new-hampshire".
    public let region: String
    public let savedAt: Date
    public let folder: URL
    public var id: String { trail.id }

    public var map: URL { folder.appendingPathComponent(TrailShelf.map) }
    /// Nil when the heights couldn't be had. The map works without them.
    public var heights: URL? { existing(TrailShelf.heights) }
    public var contours: URL? { existing(TrailShelf.contours) }

    /// What it takes up on the phone.
    public var bytes: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    private func existing(_ name: String) -> URL? {
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// The trails saved for offline, one folder each.
public struct TrailShelf: Sendable {
    static let map = "map.pmtiles", heights = "heights.pmtiles", contours = "contours.geojson"
    private static let about = "trail.json"

    private struct About: Codable {
        let trail: Trail
        let region: String
        let savedAt: Date
    }

    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// Newest first.
    public func saved() -> [SavedTrail] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.compactMap { name in
            let folder = self.folder.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.about)),
                  let about = try? JSONDecoder().decode(About.self, from: data) else { return nil }
            return SavedTrail(trail: about.trail, region: about.region, savedAt: about.savedAt, folder: folder)
        }
        .sorted { ($0.savedAt, $0.id) > ($1.savedAt, $1.id) }
    }

    /// Shows up on the shelf only once every file is there. Replaces an older
    /// copy of the same trail.
    func add(_ trail: Trail, region: String, files: [String: Data], at date: Date = .now) throws -> SavedTrail {
        let older = saved().filter { $0.id == trail.id }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Always a new name, because MapLibre remembers what was in a file.
        let name = UUID().uuidString
        let draft = folder.appendingPathComponent(".\(name)", isDirectory: true)
        let final = folder.appendingPathComponent(name, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: true)
            for (name, data) in files { try data.write(to: draft.appendingPathComponent(name)) }
            let about = About(trail: trail, region: region, savedAt: date)
            try JSONEncoder().encode(about).write(to: draft.appendingPathComponent(Self.about))
            try FileManager.default.moveItem(at: draft, to: final)
        } catch {
            try? FileManager.default.removeItem(at: draft)
            throw error
        }
        for old in older { try? remove(old) }
        return SavedTrail(trail: trail, region: region, savedAt: date, folder: final)
    }

    public func remove(_ saved: SavedTrail) throws { try FileManager.default.removeItem(at: saved.folder) }

    /// Removes everything on it.
    public func clear() { try? FileManager.default.removeItem(at: folder) }

    /// Clears what a download that was cut off left behind.
    public func tidy() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(".") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
