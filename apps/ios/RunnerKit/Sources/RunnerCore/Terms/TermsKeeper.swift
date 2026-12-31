import Foundation

/// Which version of the terms the owner agreed to, and when. It stays on the phone.
public struct TermsAgreement: Codable, Equatable, Sendable {
    public let version: Int
    public let date: Date

    public init(version: Int, date: Date) { (self.version, self.date) = (version, date) }
}

/// Keeps the last agreement in a file.
public struct TermsKeeper: Sendable {
    private let file: SavedFile<TermsAgreement>

    public init(folder: URL) { file = SavedFile(url: folder.appending(path: "terms.json", directoryHint: .notDirectory)) }

    /// Nil when nobody agreed yet, or when it can't be read. Then the app asks again.
    public var agreement: TermsAgreement? {
        guard case .value(let agreement) = try? file.read() else { return nil }
        return agreement
    }

    public func save(_ agreement: TermsAgreement) throws { try file.write(agreement) }
}
