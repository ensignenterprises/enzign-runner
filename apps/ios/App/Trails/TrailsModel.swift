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

    /// What a search depends on.
    struct Query: Equatable {
        let filter: TrailFilter
        let showsSaved: Bool
        let latitude: Double?
        let longitude: Double?
        let revision: Int
    }

    var filter = TrailFilter(units: RunFormat.current.units)
    /// Only the trails whose map is on the phone.
    var showsSaved = false
    /// The map asks to go back and type a name.
    var wantsSearch = false
    private(set) var catalog: TrailCatalog?
    private(set) var regions: [Region] = []
    private(set) var saved: [SavedTrail] = []
    private(set) var favorites = FavoriteTrails()
    /// The trails for the text and the filter, the closest first.
    private(set) var found: [TrailList.Found] = []
    /// Every trail on the phone, also saved ones and favorites whose region was
    /// removed.
    private(set) var list = TrailList(region: "", name: "", trails: [])
    /// Goes up when the trails in a search may be others.
    private(set) var revision = 0
    /// False until the lists on the phone are read.
    private(set) var isLoaded = false
    /// Shares from 0 to 1, by region or trail.
    private(set) var downloads: [String: Double] = [:]
    private(set) var problem: Problem?
    let whereabouts: Whereabouts

    private let source: any TrailSource
    private let listFolder: URL
    private let shelf: TrailShelf
    private let favoritesFile: FavoriteTrailsFile
    private var hasFavorites = false
    /// Only what is in the regions.
    private var listed = TrailList(region: "", name: "", trails: [])
    private var regionOf: [String: String] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    /// Stays on the phone, and never includes a place.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "trails")

    /// The folder must be left out of backups.
    init(source: any TrailSource, folder: URL, whereabouts: Whereabouts) {
        self.source = source
        self.whereabouts = whereabouts
        listFolder = folder.appending(path: "Lists", directoryHint: .isDirectory)
        shelf = TrailShelf(folder: folder.appending(path: "Saved", directoryHint: .isDirectory))
        favoritesFile = FavoriteTrailsFile(url: folder.appending(path: "favorites.json", directoryHint: .notDirectory))
        shelf.tidy()
        saved = shelf.saved()
        loadFavorites()
    }

    static func onThisPhone() -> TrailsModel {
        TrailsModel(source: WebTrailSource(), folder: .privateFolder("Trails"), whereabouts: Whereabouts())
    }

    // MARK: Search

    /// Around the phone.
    var query: Query { query(near: whereabouts.fix.map { ($0.latitude, $0.longitude) }, for: filter) }

    func query(near place: (latitude: Double, longitude: Double)?, for filter: TrailFilter) -> Query {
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
        let (regions, listed, regionOf) = await Self.read(listFolder)
        // Another one began later, so it knows about more changes.
        guard mine == reloads else { return }
        (self.regions, self.listed, self.regionOf) = (regions, listed, regionOf)
        loadFavorites()
        // Not saved yet: that waits for the next change to the favorites.
        favorites.update(from: listed)
        isLoaded = true
        revision += 1
        combine()
    }

    /// Adds what isn't in a region on the phone.
    private func combine() {
        let new = listed.adding(saved.map(\.trail) + favorites.all.map(\.trail))
        if new.count != list.count { revision += 1 }
        list = new
    }

    /// Cancel it when the query changes.
    func search(_ query: Query) async {
        guard isLoaded else { return }
        let new = await results(of: query)
        if !Task.isCancelled { found = new }
    }

    func results(of query: Query) async -> [TrailList.Found] {
        await Self.search(query.showsSaved ? TrailList(region: "", name: "", trails: saved.map(\.trail)) : list, query)
    }

    // MARK: One trail

    /// The saved map goes with the trail as it was then.
    func trail(_ id: String) -> Trail? { saved(id)?.trail ?? list.trail(id) }
    func saved(_ id: String) -> SavedTrail? { saved.first { $0.id == id } }

    // MARK: Favorites

    /// Adds a trail or takes it out. Nothing changes when it can't be saved.
    func toggleFavorite(_ trail: Trail) {
        loadFavorites()
        guard hasFavorites, let region = region(of: trail) else { return }
        var changed = favorites
        changed.toggle(trail, region: region)
        do {
            try favoritesFile.save(changed)
            favorites = changed
            combine()
        } catch {
            log.error("Saving favorites failed: \((error as NSError).code)")
        }
    }

    private func loadFavorites() {
        guard !hasFavorites else { return }
        do {
            favorites = try favoritesFile.load()
            hasFavorites = true
        } catch {
            log.error("Loading favorites failed: \((error as NSError).code)")
        }
    }

    private func region(of trail: Trail) -> String? {
        regionOf[trail.id] ?? saved(trail.id)?.region ?? favorites.region(of: trail.id)
    }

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
        let id = trail.id, region = region(of: trail)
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
        combine()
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
