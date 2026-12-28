import Foundation
import Observation
import OSLog
import RunnerCore

/// The trails on this phone, and what can be downloaded. Searching happens
/// here, so nobody learns what someone looks for or where they are.
@MainActor @Observable
final class TrailsModel {
    enum Problem: Equatable {
        case offline, failed

        init(_ error: any Error) {
            let codes: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed]
            self = (error as? URLError).map { codes.contains($0.code) } == true ? .offline : .failed
        }

        var text: String { self == .offline ? "No connection" : "Download failed" }
    }

    /// A list of trails on the phone.
    struct Region: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let count: Int
        /// Its name says which version it is.
        let file: URL
    }

    /// What the search depends on.
    struct Query: Equatable {
        let filter: TrailFilter
        let showsSaved: Bool
        let latitude: Double?
        let longitude: Double?
        let revision: Int
    }

    /// Covers the map of runs.
    var isOpen = false
    var filter = TrailFilter(units: RunFormat.current.units)
    var showsSaved = false
    private(set) var catalog: TrailCatalog?
    private(set) var regions: [Region] = []
    private(set) var saved: [SavedTrail] = []
    private(set) var found: [TrailList.Found] = []
    /// Made with the search, because it reads every trail's line.
    private(set) var lines: [MapCanvas.Line] = []
    private(set) var focus: [RouteTrack.Place] = []
    /// The trail that was tapped on the map.
    private(set) var spot: TrailList.Found?
    /// The person moved the map, so it stays there and the list follows it.
    private(set) var wasMoved = false
    /// Where the map was left, for when it is opened again.
    private(set) var camera: MapCanvas.Camera?
    /// The list is about a place on the map, not about where the phone is.
    var isElsewhere: Bool { wasMoved || center != nil }
    /// Goes up when the map should frame the trails again.
    private(set) var version = 0
    /// False until the lists on the phone are read.
    private(set) var isLoaded = false
    /// Shares from 0 to 1, by region or trail.
    private(set) var downloads: [String: Double] = [:]
    private(set) var problem: Problem?
    let whereabouts: Whereabouts

    private let source: any TrailSource
    private let listFolder: URL
    private let shelf: TrailShelf
    private var all = TrailList(region: "", name: "", trails: [])
    private var regionOf: [String: String] = [:]
    private var revision = 0
    private var center: (latitude: Double, longitude: Double)?
    private var tasks: [String: Task<Void, Never>] = [:]
    /// Stays on the phone, and never includes a place.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "trails")

    /// The folder must be left out of backups.
    init(source: any TrailSource, folder: URL, whereabouts: Whereabouts) {
        self.source = source
        self.whereabouts = whereabouts
        listFolder = folder.appending(path: "Lists", directoryHint: .isDirectory)
        shelf = TrailShelf(folder: folder.appending(path: "Saved", directoryHint: .isDirectory))
        shelf.tidy()
        saved = shelf.saved()
    }

    static func onThisPhone() -> TrailsModel {
        TrailsModel(source: WebTrailSource(), folder: .privateFolder("Trails"), whereabouts: Whereabouts())
    }

    // MARK: Search

    var query: Query {
        let place = center ?? whereabouts.fix.map { ($0.latitude, $0.longitude) }
        // About 100 m, so that walking doesn't search again with every step.
        func rounded(_ degrees: Double) -> Double { (degrees * 1000).rounded() / 1000 }
        return Query(
            filter: filter, showsSaved: showsSaved, latitude: place.map { rounded($0.latitude) },
            longitude: place.map { rounded($0.longitude) }, revision: revision
        )
    }

    /// Reads the lists on the phone. Call it when the trails are opened.
    func load() async {
        guard !isLoaded else { return }
        await reload()
    }

    private var reloads = 0

    private func reload() async {
        reloads += 1
        let mine = reloads
        let (regions, all, regionOf) = await Self.read(listFolder)
        // Another one began later, so it knows about more changes.
        guard mine == reloads else { return }
        (self.regions, self.all, self.regionOf) = (regions, all, regionOf)
        isLoaded = true
        revision += 1
    }

    /// Cancel it when the query changes.
    func search(_ query: Query) async {
        guard isLoaded else { return }
        let list = query.showsSaved ? TrailList(region: "", name: "", trails: saved.map(\.trail)) : all
        let new = await Self.search(list, query)
        guard !Task.isCancelled else { return }
        let ids = Set(new.map(\.id))
        found = new
        if let spot, !ids.contains(spot.id) { self.spot = nil }
        // A name can be anywhere, so the map goes there. Other choices keep the
        // place that someone moved it to.
        if query.filter.text != framed?.filter.text || query.showsSaved != framed?.showsSaved { wasMoved = false }
        let isNew = query.filter != framed?.filter || query.showsSaved != framed?.showsSaved
            || query.revision != framed?.revision || (framed?.latitude == nil && query.latitude != nil)
        if isNew {
            framed = query
            version += 1
        }
        draw()
    }

    /// The search that the map was last framed for.
    private var framed: Query?

    private func draw() {
        let nearest = found.prefix(filter.text.isEmpty ? 12 : 4)
        focus = nearest.flatMap(\.trail.places)
        let others = found.filter { $0.id != spot?.id }.map(\.trail.places)
        lines = []
        guard !found.isEmpty else { return }
        if !others.isEmpty {
            lines.append(MapCanvas.Line(parts: others, color: Theme.paper, width: 5))
            lines.append(MapCanvas.Line(parts: others, color: spot == nil ? Theme.ink : Theme.lineStrong, width: 2.5))
        }
        if let spot {
            lines.append(MapCanvas.Line(parts: [spot.trail.places], color: Theme.paper, width: 8))
            lines.append(MapCanvas.Line(parts: [spot.trail.places], color: Theme.ink))
        }
    }

    func moved() {
        if !wasMoved { wasMoved = true }
    }

    /// The map came to rest somewhere else. While searching for a name, the
    /// place doesn't matter.
    func settled(latitude: Double, longitude: Double, camera: MapCanvas.Camera) {
        guard wasMoved else { return }
        center = (latitude, longitude)
        self.camera = camera
    }

    /// Back to the trails around the phone.
    func showNearMe() {
        (center, wasMoved, spot, framed) = (nil, false, nil, nil)
        version += 1
        draw()
    }

    func tap(latitude: Double, longitude: Double, reach: Double) {
        spot = TrailList.nearest(latitude: latitude, longitude: longitude, within: reach, among: found)
        draw()
    }

    func showAll() {
        spot = nil
        draw()
    }

    // MARK: One trail

    func trail(_ id: String) -> Trail? { saved(id)?.trail ?? all.trail(id) }
    func saved(_ id: String) -> SavedTrail? { saved.first { $0.id == id } }

    // MARK: Downloads

    /// The region around the phone goes first.
    var offered: [TrailCatalog.Region] {
        guard let catalog else { return [] }
        let here = hereID
        return catalog.regions.sorted { ($0.id == here ? 0 : 1, $0.name) < ($1.id == here ? 0 : 1, $1.name) }
    }

    var hereID: String? { whereabouts.fix.flatMap { catalog?.region(latitude: $0.latitude, longitude: $0.longitude)?.id } }

    func region(_ id: String) -> Region? { regions.first { $0.id == id } }

    /// There is a newer list than the one on the phone.
    func isOutdated(_ region: TrailCatalog.Region) -> Bool {
        self.region(region.id).map { $0.file.lastPathComponent != region.trails.name } ?? false
    }

    func loadCatalog() async {
        problem = nil
        do {
            catalog = try TrailCatalog(data: await source.catalog())
        } catch is CancellationError {
        } catch {
            fail(error, "Reading the catalog")
        }
    }

    func download(_ region: TrailCatalog.Region) {
        run(region.id, "Downloading a region") { [source, listFolder] in
            let data = try await source.list(region.trails)
            try await Self.keep(data, of: region, in: listFolder)
            await self.reload()
        }
    }

    func remove(_ region: Region) {
        try? FileManager.default.removeItem(at: region.file)
        Task { await reload() }
    }

    /// Saves the map around a trail. It takes a few megabytes.
    func save(_ trail: Trail) {
        let id = trail.id, region = regionOf[id] ?? saved(id)?.region
        run(id, "Saving a trail") { [source, shelf] in
            if self.catalog == nil { self.catalog = try TrailCatalog(data: await source.catalog()) }
            guard let region = region.flatMap({ self.catalog?.region($0) }) else { throw CocoaError(.fileNoSuchFile) }
            let packer = TrailPacker(map: source.map(region.map), heights: { try await source.ground($0) }, read: { HeightPicture.colors($0) })
            _ = try await packer.pack(trail, region: region.id, units: RunFormat.current.units, into: shelf) { share in
                Task { @MainActor in
                    // The last ones can arrive after the end.
                    if self.downloads[id] != nil { self.downloads[id] = share }
                }
            }
            self.savedChanged()
        }
    }

    func remove(_ trail: SavedTrail) {
        do {
            try shelf.remove(trail)
        } catch {
            log.error("Removing a trail failed: \(error.localizedDescription, privacy: .public)")
        }
        savedChanged()
    }

    func cancel(_ id: String) { tasks[id]?.cancel() }

    private func savedChanged() {
        saved = shelf.saved()
        if showsSaved { revision += 1 }
    }

    private func run(_ id: String, _ what: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard tasks[id] == nil else { return }
        problem = nil
        downloads[id] = 0
        tasks[id] = Task {
            do {
                try await work()
            } catch {
                if !Task.isCancelled { fail(error, what) }
            }
            tasks[id] = nil
            downloads[id] = nil
        }
    }

    private func fail(_ error: any Error, _ what: String) {
        // The address in it would say which trail it was.
        let code = (error as NSError).code
        log.error("\(what, privacy: .public) failed: \(String(describing: type(of: error)), privacy: .public) \(code)")
        problem = Problem(error)
    }

    // Off the main thread: a state has thousands of trails.

    private nonisolated static func read(_ folder: URL) async -> ([Region], TrailList, [String: String]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var regions: [Region] = [], trails: [Trail] = [], regionOf: [String: String] = [:]
        // An update that was cut off can leave two versions. The newer wins.
        for file in files.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: file), let list = try? TrailList(data: data),
                  !regions.contains(where: { $0.id == list.region }) else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            regions.append(Region(id: list.region, name: list.name, count: list.trails.count, file: file))
            // A trail along a border can be in both lists.
            for trail in list.trails where regionOf[trail.id] == nil {
                regionOf[trail.id] = list.region
                trails.append(trail)
            }
        }
        return (regions.sorted { $0.name < $1.name }, TrailList(region: "", name: "", trails: trails), regionOf)
    }

    private nonisolated static func keep(_ data: Data, of region: TrailCatalog.Region, in folder: URL) async throws {
        // Never replaces a good list with a broken one.
        guard try TrailList(data: data).region == region.id else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Its name comes from the web, so it must not lead anywhere else.
        let name = URL(filePath: region.trails.name).lastPathComponent
        try data.write(to: folder.appending(path: name, directoryHint: .notDirectory), options: .atomic)
        // The one just downloaded is the one to keep, whatever its name.
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.lastPathComponent != name {
            if let old = try? TrailList(data: Data(contentsOf: file)), old.region == region.id {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private nonisolated static func search(_ list: TrailList, _ query: Query) async -> [TrailList.Found] {
        let place = query.latitude.flatMap { latitude in query.longitude.map { (latitude: latitude, longitude: $0) } }
        return list.search(query.filter, near: place)
    }
}
