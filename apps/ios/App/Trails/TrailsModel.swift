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
        /// In a state without a map, or in the sea.
        case nowhere

        init(_ error: any Error) {
            if error is Nowhere {
                self = .nowhere
                return
            }
            let codes: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed]
            self = (error as? URLError).map { codes.contains($0.code) } == true ? .offline : .failed
        }

        var text: String {
            switch self {
            case .offline: "No connection"
            case .failed: "Download failed"
            case .nowhere: "No map here"
            }
        }
    }

    struct Nowhere: Error {}

    /// Who has a hike that someone added.
    enum Reach { case phone, sent, everyone }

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
    /// The hikes someone drew here or got from a friend.
    private(set) var own = OwnHikes()
    /// Those that are in a region's list by now.
    private var listedOwn: Set<String> = []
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
    private let boards: TrailShelf
    private let favoritesFile: FavoriteTrailsFile
    private var hasFavorites = false
    private let ownFile: OwnHikesFile
    private var hasOwn = false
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
        ownFile = OwnHikesFile(url: folder.appending(path: "own.json", directoryHint: .notDirectory))
        boards = TrailShelf(folder: folder.appending(path: "Boards", directoryHint: .isDirectory))
        shelf.tidy()
        boards.clear()
        saved = shelf.saved()
        loadFavorites()
        loadOwn()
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
        loadOwn()
        // Not saved yet: that waits for the next change to the favorites.
        favorites.update(from: listed)
        isLoaded = true
        combine(isNew: true)
    }

    /// Adds what isn't in a region on the phone.
    private func combine(isNew: Bool = false) {
        // Own hikes come from nowhere else, so one that was deleted or changed
        // can't come back from an older copy.
        let copies = (saved.map(\.trail) + favorites.all.map(\.trail)).filter { !OwnHikes.isOwn($0.id) }
        let new = listed.adding(own.all.map(\.trail) + copies)
        if isNew || new.count != list.count { revision += 1 }
        list = new
        listedOwn = Set(own.all.filter { OwnHikes.isListed($0.trail, in: listed) }.map(\.id))
    }

    /// Cancel it when the query changes.
    func search(_ query: Query) async {
        guard isLoaded else { return }
        let new = await results(of: query)
        if !Task.isCancelled { found = new }
    }

    func results(of query: Query) async -> [TrailList.Found] {
        await Self.search(query.showsSaved ? TrailList(region: "", name: "", trails: saved.compactMap { trail($0.id) }) : list, query)
    }

    // MARK: One trail

    /// The saved map goes with the trail as it was then.
    func trail(_ id: String) -> Trail? { own.hike(id)?.trail ?? saved(id)?.trail ?? list.trail(id) }
    func saved(_ id: String) -> SavedTrail? { saved.first { $0.id == id } }

    // MARK: Favorites

    /// As they are now. An own hike that was deleted is no favorite anymore.
    var favoriteTrails: [Trail] {
        favorites.all.compactMap { OwnHikes.isOwn($0.trail.id) ? own.hike($0.trail.id)?.trail : trail($0.trail.id) ?? $0.trail }
    }

    /// Adds a trail or takes it out. Nothing changes when it can't be saved.
    func toggleFavorite(_ trail: Trail) {
        loadFavorites()
        guard hasFavorites else { return }
        var changed = favorites
        // A friend's hike can be in a state that isn't known yet.
        changed.toggle(trail, region: region(of: trail) ?? "")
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
        regionOf[trail.id] ?? own.hike(trail.id)?.region ?? saved(trail.id)?.region ?? favorites.region(of: trail.id)
    }

    // MARK: Own hikes

    /// Nil for a trail from a list.
    func reach(of id: String) -> Reach? {
        own.hike(id).map { listedOwn.contains(id) ? .everyone : $0.isSent ? .sent : .phone }
    }

    /// Keeps a new hike, or a changed one. False when it can't be saved.
    func keep(_ trail: Trail, region: String?, isMine: Bool) -> Bool {
        // Its offline map shows the old line.
        let old = saved(trail.id), isOutdated = own.hike(trail.id)?.trail.places != trail.places, isNew = own.hike(trail.id) == nil
        guard change({ $0.keep(trail, region: region, isMine: isMine) }) else { return false }
        if isOutdated {
            cancel(trail.id)
            if let old { remove(old) }
        }
        // Otherwise it would be somewhere between all trails.
        if isNew { toggleFavorite(trail) }
        return true
    }

    func markSent(_ id: String) { _ = change { $0.markSent(id) } }

    /// False when that can't be saved. Then the hike is still there.
    func removeOwn(_ id: String) -> Bool {
        guard change({ $0.remove(id) }) else { return false }
        cancel(id)
        if let saved = saved(id) { remove(saved) }
        // Doesn't show without the hike, so it may also fail.
        if let trail = favorites.all.first(where: { $0.trail.id == id })?.trail { toggleFavorite(trail) }
        return true
    }

    private func change(_ edit: (inout OwnHikes) -> Void) -> Bool {
        loadOwn()
        guard hasOwn else { return false }
        var changed = own
        edit(&changed)
        do {
            try ownFile.save(changed)
            own = changed
            combine(isNew: true)
            return true
        } catch {
            log.error("Saving own hikes failed: \((error as NSError).code)")
            return false
        }
    }

    private func loadOwn() {
        guard !hasOwn else { return }
        do {
            own = try ownFile.load()
            hasOwn = true
            // Left over when the app was closed in between.
            for old in saved where OwnHikes.isOwn(old.id) && own.hike(old.id)?.trail.places != old.trail.places { try? shelf.remove(old) }
            saved = shelf.saved()
        } catch {
            log.error("Loading own hikes failed: \((error as NSError).code)")
        }
    }

    /// Adds a hike from a file that someone else sent, and returns its id. The
    /// same file twice is the same hike.
    func open(_ file: Data) throws -> String {
        let hike = try HikeFile.trail(file, id: OwnHikes.newID())
        if let known = own.all.first(where: { $0.trail.name == hike.name && $0.trail.places == hike.places }) { return known.id }
        let region = hike.places.first.flatMap { catalog?.region(latitude: $0.latitude, longitude: $0.longitude)?.id }
        guard keep(hike, region: region, isMine: false) else { throw CocoaError(.fileWriteUnknown) }
        return hike.id
    }

    /// Gets the map around a place or a hike, to draw on. It takes a few
    /// megabytes.
    func board(_ area: Trail, onProgress: @escaping @MainActor (Double) -> Void) async throws -> SavedTrail {
        if catalog == nil { catalog = try TrailCatalog(data: await source.catalog()) }
        guard let region = region(around: area) else { throw Nowhere() }
        return try await packer(for: region).pack(area, region: region.id, units: RunFormat.current.units, into: boards) { share in
            Task { @MainActor in onProgress(share) }
        }
    }

    func clearBoards() { boards.clear() }

    /// Such as "us/new-hampshire". Nil before the catalog is there.
    func regionName(of trail: Trail) -> String? { region(of: trail) ?? region(around: trail)?.id }

    private func region(around trail: Trail) -> TrailCatalog.Region? {
        trail.places.lazy.compactMap { self.catalog?.region(latitude: $0.latitude, longitude: $0.longitude) }.first
    }

    private func packer(for region: TrailCatalog.Region) -> TrailPacker {
        TrailPacker(map: source.map(region.map), heights: { [source] in try await source.ground($0) }, read: { HeightPicture.colors($0) })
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
            guard let region = region.flatMap({ self.catalog?.region($0) }) ?? self.region(around: trail) else { throw Nowhere() }
            let new = try await self.packer(for: region).pack(trail, region: region.id, units: RunFormat.current.units, into: shelf) { share in
                Task { @MainActor in
                    // The last ones can arrive after the end.
                    if self.downloads[id] != nil { self.downloads[id] = share }
                }
            }
            // The hike was changed or deleted on the way.
            if OwnHikes.isOwn(id), self.own.hike(id)?.trail.places != trail.places { try? shelf.remove(new) }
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
        combine(isNew: showsSaved)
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
