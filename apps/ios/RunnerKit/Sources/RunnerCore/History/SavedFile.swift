import Foundation

/// One file of saved values, always written in one piece.
struct SavedFile<Value: Codable>: Sendable {
    enum Content {
        case missing, damaged
        case value(Value)
    }

    let url: URL

    /// Throws when there is a file that can't be read right now, such as
    /// before the first unlock.
    func read() throws -> Content {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        }
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"
        )
        return (try? decoder.decode(Value.self, from: data)).map(Content.value) ?? .damaged
    }

    /// For something the owner chose, which can't be worked out again. Throws
    /// when the file can't be read right now. Don't save then, because that
    /// would replace choices nobody has seen.
    func load(orNew new: Value) throws -> Value {
        switch try read() {
        case .value(let value): return value
        case .missing: return new
        case .damaged:
            // Keep it, in case it can still be repaired by hand.
            let aside = url.appendingPathExtension("damaged")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            return new
        }
    }

    func write(_ value: Value) throws {
        let encoder = JSONEncoder()
        // One strange number from another app must not keep the rest from being saved.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"
        )
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}
