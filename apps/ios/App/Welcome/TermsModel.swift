import Foundation
import Observation
import OSLog
import RunnerCore

/// Whether the owner agreed to the terms as they are now.
@MainActor @Observable
final class TermsModel {
    private(set) var isAgreed: Bool
    private let keeper: TermsKeeper
    /// Stays on the phone.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "terms")

    init(folder: URL) {
        keeper = TermsKeeper(folder: folder)
        isAgreed = keeper.agreement?.version == Legal.termsVersion
    }

    /// Again when the app opens. iOS can start it before the phone was unlocked the first
    /// time, and then nothing can be read.
    func load() {
        if !isAgreed { isAgreed = keeper.agreement?.version == Legal.termsVersion }
    }

    static func onThisPhone() -> TermsModel { TermsModel(folder: .privateFolder("Terms")) }

    func agree() {
        isAgreed = true
        do {
            try keeper.save(TermsAgreement(version: Legal.termsVersion, date: .now))
        } catch {
            // It counts until the app closes, and then the app asks again.
            log.error("Saving the agreement failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
