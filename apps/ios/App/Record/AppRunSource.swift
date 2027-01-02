import Foundation
import RunnerCore
import RunnerHealth

/// Every run the app can show: Health's, and its own that Health doesn't have
/// yet or isn't allowed to have.
struct AppRunSource: RunSource {
    let health: any RunSource
    let shelf: RecordingShelf

    func needsAccess() async throws -> Bool {
        try await health.needsAccess() && shelf.finished().isEmpty
    }

    func requestAccess() async throws { try await health.requestAccess() }

    func runs(before date: Date?, limit: Int) async throws -> [HealthRun] {
        // Health answers with an error until it was asked for access.
        let page = try await health.needsAccess() ? [] : health.runs(before: date, limit: limit)
        return HealthRun.page(page, adding: shelf.finished(), before: date, limit: limit)
    }

    func everyRun() async throws -> (runs: [HealthRun], isComplete: Bool) {
        // The shelf comes first. A run that moves to Health in between then
        // shows up in both, and not in neither.
        let own = try shelf.everyFinished(), found = try await health.everyRun()
        return (HealthRun.page(found.runs, adding: own, before: nil, limit: .max), found.isComplete)
    }

    func recording(of id: UUID) async throws -> RunRecording {
        if let item = shelf.item(id) {
            let run = item.recorder.recording()
            guard let store = health as? HealthRunStore else { return run }
            return await store.supplement(run, withEnergy: true)
        }
        return try await health.recording(of: id)
    }

    func movement(of id: UUID) async throws -> RunRecording {
        if let item = shelf.item(id) {
            let run = item.recorder.recording()
            guard let store = health as? HealthRunStore else { return run }
            return await store.supplement(run, withEnergy: false)
        }
        return try await health.movement(of: id)
    }

    func routeOnly(of id: UUID) async throws -> RunRecording {
        if let item = shelf.item(id) { return item.recorder.recording() }
        return try await health.routeOnly(of: id)
    }
}

/// Copies finished runs to Health, or nowhere in UI tests.
protocol RunKeeper: Sendable {
    var isAllowed: Bool { get }
    func requestAccess() async throws
    func save(_ recording: RunRecording, id: UUID) async throws
}

extension HealthRunWriter: RunKeeper {}

extension RecordingShelf {
    /// Left out of iCloud backups, where health data doesn't belong.
    static func onThisPhone() -> RecordingShelf {
        RecordingShelf(folder: .privateFolder("Runs"))
    }
}

extension URL {
    /// A folder of the app that is left out of iCloud backups.
    static func privateFolder(_ name: String) -> URL {
        var folder = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return folder
    }
}
