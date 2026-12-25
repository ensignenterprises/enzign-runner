import Foundation
import RunnerCore
import RunnerHealth

/// Every run the app can show: Health's, and its own that Health doesn't have
/// yet or isn't allowed to have.
struct AppRunSource: RunSource {
    let health: any RunSource
    let shelf: RecordingShelf

    func needsAccess() async throws -> Bool {
        try await health.needsAccess() && own().isEmpty
    }

    func requestAccess() async throws { try await health.requestAccess() }

    func runs(before date: Date?, limit: Int) async throws -> [HealthRun] {
        // Health answers with an error until it was asked for access.
        let page = try await health.needsAccess() ? [] : health.runs(before: date, limit: limit)
        return HealthRun.page(page, adding: own().map(HealthRun.init), before: date, limit: limit)
    }

    func recording(of id: UUID) async throws -> RunRecording {
        if let item = shelf.item(id) { return item.recorder.recording() }
        return try await health.recording(of: id)
    }

    func routeOnly(of id: UUID) async throws -> RunRecording {
        if let item = shelf.item(id) { return item.recorder.recording() }
        return try await health.routeOnly(of: id)
    }

    private func own() -> [RecordingShelf.Item] { shelf.items().filter { $0.recorder.state == .finished } }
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
        var folder = URL.applicationSupportDirectory.appending(path: "Runs", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return RecordingShelf(folder: folder)
    }
}
