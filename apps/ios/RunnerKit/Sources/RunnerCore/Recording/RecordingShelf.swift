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

    /// Every readable run, oldest first.
    public func items() -> [Item] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard file.pathExtension == Self.type, let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent)
            else { return nil }
            return item(id)
        }
        .sorted { $0.recorder.startedAt < $1.recorder.startedAt }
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
    }

    private static let type = "jsonl"

    private func file(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension(Self.type)
    }
}

/// Writes one run's events to its file as they happen.
public final class RecordingJournal {
    private let file: FileHandle
    private let encoder = JSONEncoder()
    /// Events that couldn't be written yet, such as on a full disk.
    private var waiting: [RunRecorder.Event] = []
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
        if try file.read(upToCount: 1) != Data([UInt8(ascii: "\n")]) { try file.write(contentsOf: Data("\n".utf8)) }
    }

    deinit { try? file.close() }

    /// False while events are waiting to be written.
    public var isSaved: Bool { waiting.isEmpty }

    public func add(_ event: RunRecorder.Event) {
        waiting.append(event)
        do {
            let end = try file.seekToEnd()
            do {
                try file.write(contentsOf: waiting.reduce(into: Data()) { lines, event in
                    lines += try encoder.encode(event)
                    lines.append(UInt8(ascii: "\n"))
                })
            } catch {
                // Take back half a write, or trying again would add it twice.
                try file.truncate(atOffset: end)
                throw error
            }
            waiting = []
            unsynced += 1
            // A crash of the app loses nothing. This is for a dead battery.
            if unsynced >= 15 { try sync() }
        } catch {
            // Stays in `waiting` and goes with the next event.
        }
    }

    public func sync() throws {
        try file.synchronize()
        unsynced = 0
    }
}
