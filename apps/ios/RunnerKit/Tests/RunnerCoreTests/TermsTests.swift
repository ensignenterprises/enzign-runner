import Foundation
import RunnerCore
import Testing

struct TermsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    @Test func remembersTheLastAgreement() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(TermsKeeper(folder: folder).agreement == nil)
        let first = TermsAgreement(version: 1, date: Date(timeIntervalSince1970: 1_800_000_000))
        try TermsKeeper(folder: folder).save(first)
        #expect(TermsKeeper(folder: folder).agreement == first)
        let second = TermsAgreement(version: 2, date: Date(timeIntervalSince1970: 1_810_000_000))
        try TermsKeeper(folder: folder).save(second)
        #expect(TermsKeeper(folder: folder).agreement == second)
    }

    @Test func asksAgainWhenTheFileIsDamaged() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try TermsKeeper(folder: folder).save(TermsAgreement(version: 1, date: .now))
        try Data("broken".utf8).write(to: folder.appending(path: "terms.json"))
        #expect(TermsKeeper(folder: folder).agreement == nil)
    }
}
