import Foundation

/// The app's own runs, one file each, kept until Apple Health has them. A file
/// is a list of events with one per line, so a crash can cost at most the last.
public struct RecordingShelf: Sendable {
    public struct Item: Identifiable, Sendable {
        public let id: UUID
        public let recorder: RunRecorder
    }

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// Finished runs, as they show in the list. The first look at one saves
    /// this summary beside it, because reading a long run takes a while.
    public func finished() -> [HealthRun] {
        ids(Self.type).compactMap { id in
            if let data = try? Data(contentsOf: file(id, Self.summary)),
               let run = try? JSONDecoder().decode(HealthRun.self, from: data) { return run }
            guard let item = item(id), item.recorder.state == .finished else { return nil }
            let run = HealthRun(item)
            try? JSONEncoder().encode(run).write(to: file(id, Self.summary), options: .atomic)
            return run
        }
    }

    /// Like `finished`, but fails when something on the shelf can't be read,
    /// instead of leaving it out as if it were gone.
    public func everyFinished() throws -> [HealthRun] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        _ = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let finished = finished(), found = Set(finished.map(\.id))
        // The others should be runs without an end.
        for id in ids(Self.type) where !found.contains(id) { _ = try Data(contentsOf: file(id)) }
        return finished
    }

    /// The newest run that was cut off before its finish.
    public func interrupted() -> Item? {
        let finished = Set(ids(Self.summary))
        return ids(Self.type).filter { !finished.contains($0) }.compactMap(item)
            .filter { $0.recorder.state != .finished }
            .max { $0.recorder.startedAt < $1.recorder.startedAt }
    }

    /// Gives every finished run to `save`, and lets go of it only when that
    /// worked. Returns what went wrong.
    public func handOver(_ save: (RunRecording, UUID) async throws -> Void) async -> [any Error] {
        var problems: [any Error] = []
        for run in finished() {
            guard let item = item(run.id) else { continue }
            do {
                try await save(item.recorder.recording(), run.id)
                try remove(run.id)
            } catch {
                problems.append(error)
            }
        }
        return problems
    }

    public func item(_ id: UUID) -> Item? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        let decoder = JSONDecoder()
        // The last line can be cut off in the middle.
        let events = data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? decoder.decode(RunRecorder.Event.self, from: Data($0))
        }
        return RunRecorder(events).map { Item(id: id, recorder: $0) }
    }

    /// Opens a run's file for more events, creating it when it's new.
    public func journal(_ id: UUID) throws -> RecordingJournal {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try RecordingJournal(file(id))
    }

    public func remove(_ id: UUID) throws {
        try FileManager.default.removeItem(at: file(id))
        try? FileManager.default.removeItem(at: file(id, Self.summary))
    }

    private static let type = "jsonl"
    private static let summary = "json"

    private func file(_ id: UUID, _ type: String = type) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension(type)
    }

    private func ids(_ type: String) -> [UUID] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == type }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }
}

/// Writes one run's events to its file as they happen.
public final class RecordingJournal {
    public enum Failure: Error {
        case notWritten
    }

    private let file: FileHandle
    private let encoder = JSONEncoder()
    /// Lines that couldn't be written yet, such as on a full disk.
    private var waiting = Data()
    private var skips = 0
    private var unsynced = 0

    fileprivate init(_ url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data().write(to: url)
        }
        file = try FileHandle(forUpdating: url)
        let end = try file.seekToEnd()
        guard end > 0 else { return }
        // Don't add to a line that a crash cut off.
        try file.seek(toOffset: end - 1)
        if try file.read(upToCount: 1) != Data([Self.newline]) { try file.write(contentsOf: Data([Self.newline])) }
    }

    deinit { try? file.close() }

    /// False while events are waiting to be written.
    public var isSaved: Bool { waiting.isEmpty }

    public func add(_ event: RunRecorder.Event) {
        // A reading that can't be written must not hold up the others.
        guard let line = try? encoder.encode(event) else { return }
        waiting += line
        waiting.append(Self.newline)
        // On a full disk, trying every second would only cost battery.
        if skips > 0 { return skips -= 1 }
        do {
            try write()
            unsynced += 1
            // A crash of the app loses nothing. This is for a dead battery.
            if unsynced >= 15 { try sync() }
        } catch {
            skips = 10
        }
    }

    /// Makes sure that everything is on disk, or says that it isn't.
    public func sync() throws {
        try write()
        try file.synchronize()
        unsynced = 0
    }

    private func write() throws {
        guard !waiting.isEmpty else { return }
        let end = try file.seekToEnd()
        do {
            try output(waiting)
        } catch {
            // Take back half a write, or trying again would add it twice.
            try file.truncate(atOffset: end)
            throw error
        }
        waiting = Data()
    }

    /// Tests put a full disk here.
    var isDiskFull = false

    private func output(_ data: Data) throws {
        if isDiskFull { throw Failure.notWritten }
        try file.write(contentsOf: data)
    }

    private static let newline = UInt8(ascii: "\n")
}
