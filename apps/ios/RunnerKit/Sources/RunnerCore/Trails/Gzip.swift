import Foundation

/// Unpacks gzip data. Apple's Compression doesn't exist on Linux, where this
/// package is tested, so there is one way that works everywhere.
enum Gzip {
    enum Problem: Error { case damaged }

    static func isPacked(_ data: Data) -> Bool { data.starts(with: [0x1F, 0x8B]) }

    /// `limit` keeps a damaged or hostile file from filling the memory.
    static func unpacked(_ data: Data, limit: Int = 256 << 20) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { throw Problem.damaged }
        let flags = bytes[3]
        var start = 10
        if flags & 4 != 0 { start += 2 + Int(bytes[start]) + Int(bytes[start + 1]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {
            while start < bytes.count, bytes[start] != 0 { start += 1 }
            start += 1
        }
        if flags & 2 != 0 { start += 2 }
        guard start < bytes.count - 8 else { throw Problem.damaged }

        let end = bytes.count - 8
        let size = number(bytes, at: end + 4)
        guard size <= limit else { throw Problem.damaged }
        let out = try bytes.withUnsafeBufferPointer { all in
            var inflater = Inflater(input: UnsafeBufferPointer(rebasing: all[start..<end]), size: size)
            return try inflater.run()
        }
        guard out.count == size, Int(checksum(out)) == number(bytes, at: end) else { throw Problem.damaged }
        return Data(out)
    }

    private static func number(_ bytes: [UInt8], at start: Int) -> Int {
        (0..<4).reduce(0) { $0 | Int(bytes[start + $1]) << (8 * $1) }
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ value >> 1 : value >> 1 }
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt32 {
        let table = table
        return ~bytes.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ $0 >> 8 }
    }
}

/// RFC 1951.
private struct Inflater {
    let input: UnsafeBufferPointer<UInt8>
    /// What the file says it holds. More than that is damage.
    let size: Int
    private var next = 0
    private var held: UInt32 = 0
    private var bits = 0
    private var out: [UInt8] = []

    init(input: UnsafeBufferPointer<UInt8>, size: Int) {
        self.input = input
        self.size = size
        out.reserveCapacity(size)
    }

    mutating func run() throws -> [UInt8] {
        var isLast = false
        while !isLast {
            isLast = try take(1) == 1
            switch try take(2) {
            case 0: try copyStored()
            case 1: try unpack(Self.fixedLiterals, Self.fixedDistances)
            case 2:
                let (literals, distances) = try readCodes()
                try unpack(literals, distances)
            default: throw Gzip.Problem.damaged
            }
        }
        return out
    }

    private mutating func take(_ count: Int) throws -> Int {
        while bits < count {
            guard next < input.count else { throw Gzip.Problem.damaged }
            held |= UInt32(input[next]) << UInt32(bits)
            next += 1
            bits += 8
        }
        let value = held & (1 << UInt32(count) - 1)
        held >>= UInt32(count)
        bits -= count
        return Int(value)
    }

    private mutating func copyStored() throws {
        held = 0
        bits = 0
        guard next + 4 <= input.count else { throw Gzip.Problem.damaged }
        let length = Int(input[next]) | Int(input[next + 1]) << 8
        let check = Int(input[next + 2]) | Int(input[next + 3]) << 8
        next += 4
        guard length == ~check & 0xFFFF, next + length <= input.count, out.count + length <= size else {
            throw Gzip.Problem.damaged
        }
        out.append(contentsOf: input[next..<next + length])
        next += length
    }

    private mutating func unpack(_ literals: Code, _ distances: Code) throws {
        while true {
            let symbol = try read(literals)
            if symbol < 256 {
                guard out.count < size else { throw Gzip.Problem.damaged }
                out.append(UInt8(symbol))
                continue
            }
            if symbol == 256 { return }
            guard symbol <= 285 else { throw Gzip.Problem.damaged }
            let length = try Self.lengths[symbol - 257] + take(Self.lengthBits[symbol - 257])
            let far = try read(distances)
            guard far < 30 else { throw Gzip.Problem.damaged }
            let back = try Self.distances[far] + take(Self.distanceBits[far])
            guard back <= out.count, out.count + length <= size else { throw Gzip.Problem.damaged }
            // It may overlap itself, so one at a time.
            for _ in 0..<length { out.append(out[out.count - back]) }
        }
    }

    /// Counts of codes by length, and the symbols in order of their codes.
    private struct Code {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init(_ lengths: [Int]) {
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            symbols = lengths.indices.filter { lengths[$0] > 0 }.sorted { (lengths[$0], $0) < (lengths[$1], $1) }
        }
    }

    private mutating func read(_ code: Code) throws -> Int {
        var value = 0, first = 0, index = 0
        for length in 1..<16 {
            value |= try take(1)
            let count = code.counts[length]
            if value - count < first {
                let at = index + value - first
                guard code.symbols.indices.contains(at) else { throw Gzip.Problem.damaged }
                return code.symbols[at]
            }
            index += count
            first = (first + count) << 1
            value <<= 1
        }
        throw Gzip.Problem.damaged
    }

    private mutating func readCodes() throws -> (Code, Code) {
        let literals = try take(5) + 257, distances = try take(5) + 1, count = try take(4) + 4
        guard literals <= 286, distances <= 30 else { throw Gzip.Problem.damaged }
        var short = [Int](repeating: 0, count: 19)
        for place in Self.order.prefix(count) { short[place] = try take(3) }
        let code = Code(short)
        var lengths: [Int] = []
        while lengths.count < literals + distances {
            let symbol = try read(code)
            switch symbol {
            case 0..<16: lengths.append(symbol)
            case 16:
                guard let last = lengths.last else { throw Gzip.Problem.damaged }
                lengths += Array(repeating: last, count: try take(2) + 3)
            case 17: lengths += Array(repeating: 0, count: try take(3) + 3)
            default: lengths += Array(repeating: 0, count: try take(7) + 11)
            }
        }
        guard lengths.count == literals + distances else { throw Gzip.Problem.damaged }
        return (Code(Array(lengths[..<literals])), Code(Array(lengths[literals...])))
    }

    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let lengths = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    ]
    private static let lengthBits = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distances = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
        8193, 12289, 16385, 24577,
    ]
    private static let distanceBits = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
    ]
    private static let fixedLiterals = Code(
        Array(repeating: 8, count: 144) + Array(repeating: 9, count: 112) + Array(repeating: 7, count: 24)
            + Array(repeating: 8, count: 8)
    )
    private static let fixedDistances = Code(Array(repeating: 5, count: 30))
}
