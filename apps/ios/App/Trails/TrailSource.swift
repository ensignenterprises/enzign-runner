import CoreGraphics
import Foundation
import ImageIO
import RunnerCore

/// Where trails, maps and heights come from: the web, or files in UI tests.
protocol TrailSource: Sendable {
    func catalog() async throws -> Data
    func list(_ file: TrailCatalog.File) async throws -> Data
    func map(_ file: TrailCatalog.File) -> any ByteSource
    /// A picture of the ground's heights, or nil when there is none.
    func ground(_ tile: MapTile) async throws -> Data?
}

/// The project's files on GitHub, and public elevation data. They see which
/// region and which trail's surroundings are downloaded, and nothing else.
struct WebTrailSource: TrailSource {
    private static let files = URL(string: "https://github.com/ensignenterprises/enzign-runner/releases/download/trail-maps/")!
    private static let heights = URL(string: "https://elevation-tiles-prod.s3.amazonaws.com/terrarium/")!

    /// Keeps no cookies and leaves nothing behind.
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        settings.timeoutIntervalForRequest = 30
        return URLSession(configuration: settings)
    }()

    func catalog() async throws -> Data { try await whole("catalog.json") }
    func list(_ file: TrailCatalog.File) async throws -> Data { try await whole(file.name) }
    func map(_ file: TrailCatalog.File) -> any ByteSource { WebFile(url: Self.files.appending(path: file.name), session: session) }

    func ground(_ tile: MapTile) async throws -> Data? {
        let (data, response) = try await session.data(from: Self.heights.appending(path: "\(tile.zoom)/\(tile.x)/\(tile.y).png"))
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        // Not there, or not there anymore. A map without hills still helps.
        case 403, 404: return nil
        default: throw URLError(.badServerResponse)
        }
    }

    private func whole(_ name: String) async throws -> Data {
        let (data, response) = try await session.data(from: Self.files.appending(path: name))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

/// Parts of one file on a web server.
private actor WebFile: ByteSource {
    private let url: URL
    private let session: URLSession
    /// Where GitHub sent us, so that not every part has to ask again.
    private var place: URL?

    init(url: URL, session: URLSession) {
        self.url = url
        self.session = session
    }

    func bytes(_ range: Range<Int>) async throws -> Data {
        guard let place else { return try await part(range, of: url) }
        do {
            return try await part(range, of: place)
        } catch {
            // That address works only for a while.
            try Task.checkCancellation()
            self.place = nil
            return try await part(range, of: url)
        }
    }

    private func part(_ range: Range<Int>, of address: URL) async throws -> Data {
        var request = URLRequest(url: address)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        let (bytes, response) = try await session.bytes(for: request)
        // Anything else would be the map of the whole region.
        guard let response = response as? HTTPURLResponse, response.statusCode == 206 else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        place = response.url
        var data = Data()
        data.reserveCapacity(range.count)
        for try await byte in bytes {
            data.append(byte)
            guard data.count <= range.count else {
                bytes.task.cancel()
                throw URLError(.badServerResponse)
            }
        }
        return data
    }
}

enum HeightPicture {
    /// Red, green, blue and alpha of each square, row by row. Drawn in the
    /// picture's own colors, because adjusting them would change the heights.
    static func colors(_ data: Data) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width <= 1024, image.height <= 1024 else { return nil }
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        var colors = [UInt8](repeating: 0, count: 4 * image.width * image.height)
        let isDrawn = colors.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: 4 * image.width, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return isDrawn ? colors : nil
    }
}
