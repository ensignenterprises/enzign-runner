import Foundation

/// Somewhere that hands out parts of a file, such as a web server.
public protocol ByteSource: Sendable {
    func bytes(_ range: Range<Int>) async throws -> Data
}

/// A file on the phone.
public struct FileBytes: ByteSource {
    private let url: URL

    public init(url: URL) { self.url = url }

    public func bytes(_ range: Range<Int>) async throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: UInt64(range.lowerBound))
        return try file.read(upToCount: range.count) ?? Data()
    }
}

/// Reads single tiles out of a PMTiles archive without loading the rest, so a
/// phone can take one trail out of the map of a whole state.
/// https://github.com/protomaps/PMTiles/blob/main/spec/v3/spec.md
public actor TileArchive {
    public enum Problem: Error { case damaged, tooLarge }

    enum Compression: UInt8 { case none = 1, gzip = 2 }
    enum Kind: UInt8 { case vector = 1, png = 2 }

    struct Header: Equatable {
        static let size = 127

        var root: Range<Int>
        var leaves: Range<Int>
        var tiles: Range<Int>
        var directories: Compression
        var compression: UInt8
        var kind: UInt8
    }

    struct Entry: Equatable {
        var number: UInt64
        /// How many tiles in a row are the same. Zero points to more entries.
        var run: Int
        var offset: Int
        var length: Int
    }

    private let source: any ByteSource
    private var header: Header?
    private var root: [Entry] = []
    private var leaves: [Int: [Entry]] = [:]
    /// Entries read so far. A state has about 40,000 in all.
    private var held = 0

    public init(_ source: any ByteSource) { self.source = source }

    /// The tiles that exist, packed as in the archive. `onProgress` gets the
    /// bytes received and all that will be.
    public func tiles(
        _ wanted: Set<MapTile>, onProgress: @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> [MapTile: Data] {
        let header = try await open()
        var found: [(tile: MapTile, range: Range<Int>)] = []
        for tile in wanted.sorted(by: { $0.number < $1.number }) {
            guard let entry = try await entry(tile.number, header) else { continue }
            let start = header.tiles.lowerBound + entry.offset
            guard entry.offset >= 0, entry.length > 0, start + entry.length <= header.tiles.upperBound else { throw Problem.damaged }
            found.append((tile, start..<start + entry.length))
        }
        let parts = Self.merged(found.map(\.range)), all = parts.reduce(0) { $0 + $1.count }
        // Many tiles can point to the same bytes, so count them as they come out.
        let unpacked = found.reduce(0) { $0 + min($1.range.count, Self.most) }
        guard all <= Self.most, unpacked <= Self.most else { throw Problem.tooLarge }
        var loaded: [(range: Range<Int>, data: Data)] = [], done = 0
        onProgress(0, all)
        for part in parts {
            try Task.checkCancellation()
            loaded.append((part, try await read(part)))
            done += part.count
            onProgress(done, all)
        }
        var tiles: [MapTile: Data] = [:]
        for (tile, range) in found {
            guard let part = loaded.first(where: { $0.range.contains(range.lowerBound) }) else { continue }
            let start = part.data.startIndex + range.lowerBound - part.range.lowerBound
            tiles[tile] = Data(part.data[start..<start + range.count])
        }
        return tiles
    }

    /// Bytes. The longest trails need about a tenth of it.
    private static let most = 60 << 20

    /// One request for tiles that are nearly next to each other.
    static func merged(_ ranges: [Range<Int>], gap: Int = 32 << 10) -> [Range<Int>] {
        ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { parts, range in
            if let last = parts.last, range.lowerBound <= last.upperBound + gap {
                parts[parts.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                parts.append(range)
            }
        }
    }

    private func read(_ range: Range<Int>) async throws -> Data {
        let data = try await source.bytes(range)
        guard data.count == range.count else { throw Problem.damaged }
        return data
    }

    private func open() async throws -> Header {
        if let header { return header }
        // The first entries always fit in here.
        let start = try await source.bytes(0..<16 << 10), header = try Self.header(start)
        guard header.root.upperBound <= start.count else { throw Problem.damaged }
        root = try hold(start.dropFirst(header.root.lowerBound).prefix(header.root.count), header)
        self.header = header
        return header
    }

    private func entry(_ number: UInt64, _ header: Header) async throws -> Entry? {
        var entries = root
        // Never deeper than this, so a damaged file can't loop.
        for _ in 0..<4 {
            guard let entry = Self.last(in: entries, upTo: number) else { return nil }
            if entry.run > 0 { return number < entry.number + UInt64(entry.run) ? entry : nil }
            if let known = leaves[entry.offset] {
                entries = known
            } else {
                let start = header.leaves.lowerBound + entry.offset
                guard entry.offset >= 0, start + entry.length <= header.leaves.upperBound, entry.length < 4 << 20 else {
                    throw Problem.damaged
                }
                entries = try hold(try await read(start..<start + entry.length), header)
                leaves[entry.offset] = entries
            }
        }
        throw Problem.damaged
    }

    private func hold(_ data: Data, _ header: Header) throws -> [Entry] {
        let entries = try Self.entries(data, header.directories, atMost: Self.mostEntries - held)
        held += entries.count
        return entries
    }

    /// Takes about 32 MB.
    private static let mostEntries = 1_000_000

    private static func last(in entries: [Entry], upTo number: UInt64) -> Entry? {
        var low = 0, high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].number <= number { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? entries[low - 1] : nil
    }

    // MARK: Format

    static func header(_ data: Data) throws -> Header {
        let bytes = [UInt8](data.prefix(Header.size))
        guard bytes.count == Header.size, bytes.starts(with: Array("PMTiles".utf8)), bytes[7] == 3 else { throw Problem.damaged }
        func number(_ start: Int) throws -> Int {
            let value = (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[start + $1]) << (8 * UInt64($1)) }
            // Keeps sums of two from overflowing.
            guard value < 1 << 60 else { throw Problem.damaged }
            return Int(value)
        }
        func range(_ start: Int) throws -> Range<Int> {
            let first = try number(start)
            return first..<first + (try number(start + 8))
        }
        guard let directories = Compression(rawValue: bytes[97]) else { throw Problem.damaged }
        return Header(
            root: try range(8), leaves: try range(40), tiles: try range(56),
            directories: directories, compression: bytes[98], kind: bytes[99]
        )
    }

    static func entries(_ data: Data, _ compression: Compression, atMost most: Int = 1_000_000) throws -> [Entry] {
        let bytes = [UInt8](compression == .gzip ? try Gzip.unpacked(data, limit: 16 << 20) : data)
        var next = 0
        func number() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard next < bytes.count else { throw Problem.damaged }
                value |= UInt64(bytes[next] & 0x7F) << shift
                next += 1
                if bytes[next - 1] < 0x80 { return value }
            }
            throw Problem.damaged
        }
        func small() throws -> Int {
            let value = try number()
            guard value < 1 << 60 else { throw Problem.damaged }
            return Int(value)
        }
        let count = try small()
        // Each takes at least four bytes.
        guard count <= bytes.count / 4, count <= most else { throw Problem.damaged }
        var entries = [Entry](repeating: Entry(number: 0, run: 0, offset: 0, length: 0), count: count), last: UInt64 = 0
        for index in entries.indices {
            let (sum, isTooMuch) = last.addingReportingOverflow(try number())
            guard !isTooMuch, sum < 1 << 62 else { throw Problem.damaged }
            last = sum
            entries[index].number = sum
        }
        for index in entries.indices { entries[index].run = try small() }
        for index in entries.indices { entries[index].length = try small() }
        for index in entries.indices {
            let value = try small()
            if value > 0 {
                entries[index].offset = value - 1
            } else {
                guard index > 0 else { throw Problem.damaged }
                entries[index].offset = entries[index - 1].offset + entries[index - 1].length
            }
            // Many of these in a row could add up to more than a number holds.
            guard entries[index].offset < 1 << 60 else { throw Problem.damaged }
        }
        return entries
    }

    /// An archive with only these tiles, for a map that works offline.
    static func file(_ tiles: [MapTile: Data], kind: Kind, compression: Compression) throws -> Data {
        guard !tiles.isEmpty else { throw Problem.damaged }
        let sorted = tiles.sorted { $0.key.number < $1.key.number }
        func packed(_ value: UInt64) -> [UInt8] {
            var value = value, bytes: [UInt8] = []
            while value >= 0x80 {
                bytes.append(UInt8(value & 0x7F) | 0x80)
                value >>= 7
            }
            return bytes + [UInt8(value)]
        }
        var body = Data(), offsets: [UInt64] = []
        // The sea and large forests repeat the same tile many times.
        var known: [Data: UInt64] = [:]
        for (_, data) in sorted {
            if let offset = known[data] {
                offsets.append(offset)
            } else {
                offsets.append(UInt64(body.count))
                known[data] = UInt64(body.count)
                body.append(data)
            }
        }
        var root = packed(UInt64(sorted.count)), last: UInt64 = 0
        for (tile, _) in sorted {
            root += packed(tile.number - last)
            last = tile.number
        }
        for _ in sorted { root += packed(1) }
        for (_, data) in sorted { root += packed(UInt64(data.count)) }
        for offset in offsets { root += packed(offset + 1) }
        let details = Array("{}".utf8)

        func fixed(_ value: some FixedWidthInteger) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
        let rootEnd = Header.size + root.count, bodyStart = rootEnd + details.count
        var header = Array("PMTiles".utf8) + [3]
        for value in [Header.size, root.count, rootEnd, details.count, bodyStart, 0, bodyStart, body.count] {
            header += fixed(UInt64(value))
        }
        for value in [sorted.count, sorted.count, known.count] { header += fixed(UInt64(value)) }
        let zooms = tiles.keys.map(\.zoom), deepest = tiles.keys.filter { $0.zoom == zooms.max() }
        // Not clustered, because repeats point back.
        header += [0, Compression.none.rawValue, compression.rawValue, kind.rawValue]
        header += [UInt8(zooms.min() ?? 0), UInt8(zooms.max() ?? 0)]
        let side = Double(1 << (zooms.max() ?? 0))
        let low = MapTile.place(x: Double(deepest.map(\.x).min() ?? 0) / side, y: Double((deepest.map(\.y).max() ?? 0) + 1) / side)
        let high = MapTile.place(x: Double((deepest.map(\.x).max() ?? 0) + 1) / side, y: Double(deepest.map(\.y).min() ?? 0) / side)
        func degrees(_ value: Double) -> [UInt8] { fixed(Int32((value * 1e7).rounded())) }
        header += degrees(low.longitude) + degrees(low.latitude) + degrees(high.longitude) + degrees(high.latitude)
        header += [UInt8(zooms.max() ?? 0)]
        header += degrees((low.longitude + high.longitude) / 2) + degrees((low.latitude + high.latitude) / 2)
        return Data(header + root + details) + body
    }
}
